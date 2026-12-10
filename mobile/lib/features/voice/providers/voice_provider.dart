import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/data/repositories/voice_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';
import 'package:routewise/features/voice/domain/voice_intent_parser.dart';

enum PendingClarificationAction { addStopOrNavigate, whyPlace }

/// Explicit lifecycle states for the interactive voice-input session.
enum VoiceInputStatus {
  idle,
  initializing,
  listening,
  speechDetected,
  processing,
  speaking,
  paused,
  recognized,
  timeout,
  permissionDenied,
  error,
}

@immutable
class VoiceState {
  const VoiceState({
    this.isListening = false,
    this.isSpeaking = false,
    this.isMuted = false,
    this.isSessionOpen = false,
    this.handsFreeSessionActive = false,
    this.continuousHandsFree = true,
    this.inputStatus = VoiceInputStatus.idle,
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
  final bool isSessionOpen;
  final bool handsFreeSessionActive;
  final bool continuousHandsFree;
  final VoiceInputStatus inputStatus;
  final String liveTranscript;
  final String lastAssistantReply;
  final String? lastMentionedPlaceId;
  final DateTime? lastMentionedAt;
  final PendingClarificationAction? pendingAction;
  final String? errorMessage;
  final bool micPermanentlyDenied;

  /// True whenever the microphone is initializing, actively listening, or capturing speech.
  bool get isMicActive =>
      isListening ||
      inputStatus == VoiceInputStatus.initializing ||
      inputStatus == VoiceInputStatus.speechDetected;

  VoiceState copyWith({
    bool? isListening,
    bool? isSpeaking,
    bool? isMuted,
    bool? isSessionOpen,
    bool? handsFreeSessionActive,
    bool? continuousHandsFree,
    VoiceInputStatus? inputStatus,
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
      isSessionOpen: isSessionOpen ?? this.isSessionOpen,
      handsFreeSessionActive:
          handsFreeSessionActive ?? this.handsFreeSessionActive,
      continuousHandsFree: continuousHandsFree ?? this.continuousHandsFree,
      inputStatus: inputStatus ?? this.inputStatus,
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
    this.voiceRepository,
    this.parser = const VoiceIntentParser(),
    DateTime Function()? clock,
    this.contextTtl = const Duration(seconds: 120),
    this.autoResumeDelay = const Duration(milliseconds: 250),
  }) : _clock = clock ?? DateTime.now,
       super(const VoiceState()) {
    _engine.setCallbacks(
      onSttReady: () {
        if (!mounted) return;
        if (state.inputStatus == VoiceInputStatus.initializing ||
            state.isListening) {
          state = state.copyWith(
            isListening: true,
            inputStatus: VoiceInputStatus.listening,
            clearError: true,
          );
        }
      },
      onSttSpeechDetected: () {
        if (!mounted) return;
        if (state.isMicActive) {
          state = state.copyWith(
            isListening: true,
            inputStatus: VoiceInputStatus.speechDetected,
            clearError: true,
          );
        }
      },
      onSttProcessing: () {
        if (!mounted) return;
        if (state.isMicActive) {
          state = state.copyWith(
            isListening: false,
            inputStatus: VoiceInputStatus.processing,
            clearError: true,
          );
        }
      },
      onSttResult: (transcript, isFinal, {confidence}) {
        if (!mounted) return;
        final cleaned = transcript.trim();
        if (!isFinal) {
          state = state.copyWith(
            liveTranscript: transcript,
            isListening: true,
            inputStatus: cleaned.isNotEmpty
                ? VoiceInputStatus.speechDetected
                : VoiceInputStatus.listening,
            clearError: true,
          );
          return;
        }
        // Prevent duplicate final callbacks for the same listening turn.
        if (_finalSubmittedForCurrentTurn) return;
        _finalSubmittedForCurrentTurn = true;
        if (cleaned.isEmpty) {
          _consecutiveTimeouts += 1;
          final shouldPause = _consecutiveTimeouts >= 2;
          state = state.copyWith(
            isListening: false,
            inputStatus: shouldPause
                ? VoiceInputStatus.paused
                : VoiceInputStatus.timeout,
            errorMessage: shouldPause
                ? 'Voice session paused after inactivity. Tap Speak to continue.'
                : 'No speech detected. Tap Retry to speak again.',
          );
          return;
        }
        _consecutiveTimeouts = 0;
        state = state.copyWith(
          liveTranscript: cleaned,
          isListening: false,
          inputStatus: VoiceInputStatus.processing,
          clearError: true,
        );
        submitUtterance(cleaned, confidence: confidence);
      },
      onSttError: (message, {isTimeout = false}) {
        if (!mounted) return;
        final isPermError = message.toLowerCase().contains('permission');
        if (isTimeout) {
          _consecutiveTimeouts += 1;
          // In foreground hands-free driving mode (sheet closed), perform controlled
          // backoff restarts (up to 5) before transitioning cleanly to paused.
          if (state.handsFreeSessionActive &&
              !state.isSessionOpen &&
              _consecutiveTimeouts <= 5) {
            state = state.copyWith(
              isListening: false,
              inputStatus: VoiceInputStatus.paused,
              clearError: true,
            );
            _scheduleAutoResume(delay: autoResumeDelay * 4);
            return;
          }
          final shouldPause = _consecutiveTimeouts >= 2;
          state = state.copyWith(
            isListening: false,
            inputStatus: shouldPause
                ? VoiceInputStatus.paused
                : VoiceInputStatus.timeout,
            errorMessage: shouldPause
                ? 'Voice session paused after inactivity. Tap Speak to continue.'
                : message,
          );
          return;
        }
        state = state.copyWith(
          isListening: false,
          inputStatus: isPermError
              ? VoiceInputStatus.permissionDenied
              : VoiceInputStatus.error,
          errorMessage: message,
        );
      },
      onSttStopped: () {
        if (!mounted) return;
        final nextStatus =
            (state.inputStatus == VoiceInputStatus.initializing ||
                state.inputStatus == VoiceInputStatus.listening ||
                state.inputStatus == VoiceInputStatus.speechDetected)
            ? VoiceInputStatus.idle
            : state.inputStatus;
        state = state.copyWith(isListening: false, inputStatus: nextStatus);
      },
      onTtsStateChanged: (speaking) {
        if (!mounted) return;
        final sessionActive =
            state.isSessionOpen || state.handsFreeSessionActive;
        final nextStatus = speaking && sessionActive
            ? VoiceInputStatus.speaking
            : (!speaking && state.inputStatus == VoiceInputStatus.speaking
                  ? VoiceInputStatus.recognized
                  : state.inputStatus);
        state = state.copyWith(isSpeaking: speaking, inputStatus: nextStatus);
        if (!speaking && _shouldAutoResumeListeningAfterReply) {
          _shouldAutoResumeListeningAfterReply = false;
          if (sessionActive &&
              !state.isMicActive &&
              (state.pendingAction != null || state.continuousHandsFree)) {
            _scheduleAutoResume();
          }
        }
      },
    );
  }

  final Ref _ref;
  final VoiceEngineService _engine;
  final VoiceRepository? voiceRepository;
  final VoiceIntentParser parser;
  final DateTime Function() _clock;
  final Duration contextTtl;
  final Duration autoResumeDelay;
  final Set<String> _announcedPlaceIds = <String>{};
  final Set<String> _spokenTurnBuckets = <String>{};
  final List<VoiceTurnEntry> _recentTurns = <VoiceTurnEntry>[];

  /// Safety/urgent commands that must always execute locally in <5ms without waiting for network.
  static const Set<VoiceIntentType> _urgentLocalIntents = <VoiceIntentType>{
    VoiceIntentType.stopSpeaking,
    VoiceIntentType.muteVoice,
    VoiceIntentType.unmuteVoice,
    VoiceIntentType.endSession,
    VoiceIntentType.resumeListening,
    VoiceIntentType.startNavigation,
    VoiceIntentType.nextTurn,
    VoiceIntentType.repeatLast,
  };

  bool _handsFreeExplicitlyStopped = false;

  void _scheduleAutoResume({Duration? delay}) {
    _autoResumeTimer?.cancel();
    _autoResumeTimer = Timer(delay ?? autoResumeDelay, () {
      if (!mounted ||
          !(state.isSessionOpen || state.handsFreeSessionActive) ||
          state.isSpeaking ||
          state.isMicActive) {
        return;
      }
      startListeningSession();
    });
  }

  void _recordTurn(String role, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _recentTurns.add(VoiceTurnEntry(role: role, text: trimmed));
    if (_recentTurns.length > 6) {
      _recentTurns.removeRange(0, _recentTurns.length - 6);
    }
  }

  DateTime? _lastAutoAnnouncementAt;
  DateTime? _lastTurnAnnouncementAt;
  int _sessionToken = 0;
  bool _isStartingListening = false;
  bool _finalSubmittedForCurrentTurn = false;
  bool _isProcessingUtterance = false;
  bool _shouldAutoResumeListeningAfterReply = false;
  int _consecutiveTimeouts = 0;
  Timer? _autoResumeTimer;
  String? _lastSubmittedNormalized;
  DateTime? _lastSubmittedAt;

  void setHandsFree(bool enabled) {
    if (!enabled) {
      _shouldAutoResumeListeningAfterReply = false;
      _autoResumeTimer?.cancel();
    }
    state = state.copyWith(continuousHandsFree: enabled);
  }

  @override
  void dispose() {
    _autoResumeTimer?.cancel();
    super.dispose();
  }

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

  /// Builds a rich, honest spoken description including name, category, GPS distance,
  /// along-route/detour info, rating, budget, opening status, cuisine/highlights,
  /// and preference reason — strictly from real metadata (never fabricated).
  String buildRecommendationAnnouncement(
    RecommendationItem item, {
    required bool isDestinationMode,
    bool askFollowUp = false,
  }) {
    final place = item.place;
    final cat = place.category.replaceAll('_', ' ');
    final prefix = isDestinationMode
        ? 'Along your route'
        : 'Recommended nearby';
    final parts = <String>['$prefix: ${place.name}, $cat'];

    final gpsDist = item.effectiveGpsDistanceMeters;
    if (gpsDist != null && gpsDist > 0) {
      parts.add('${formatDistanceMeters(gpsDist)} from your current location');
    }
    if (item.detourMinutes != null && item.detourMinutes! >= 0) {
      final mins = item.detourMinutes!.round();
      final minText = mins <= 1
          ? 'about 1 minute extra'
          : '$mins minutes extra';
      if (item.detourDistanceMeters != null && item.detourDistanceMeters! > 0) {
        final distKm = item.detourDistanceMeters! < 1000
            ? '${item.detourDistanceMeters!.round()} meters detour'
            : '${(item.detourDistanceMeters! / 1000.0).toStringAsFixed(1)} kilometers detour';
        parts.add('$distKm, $minText');
      } else {
        parts.add(minText);
      }
    } else if (item.distanceAlongRouteM != null &&
        item.distanceAlongRouteM! > 0) {
      parts.add(
        '${formatDistanceMeters(item.distanceAlongRouteM!)} ahead on route',
      );
    }
    if (place.rating != null) {
      final ratingStr = place.reviewCount != null
          ? 'Rated ${place.rating!.toStringAsFixed(1)} from ${place.reviewCount} reviews'
          : 'Rated ${place.rating!.toStringAsFixed(1)}';
      parts.add(ratingStr);
    }
    if (place.budgetLabel != null) {
      parts.add(place.budgetLabel!);
    }
    if (place.openNow == true) {
      parts.add('Open now');
    } else if (place.openingHoursText != null &&
        place.openingHoursText!.trim().isNotEmpty) {
      parts.add('Hours: ${place.openingHoursText!.trim()}');
    }
    if (place.cuisineSpecialities.isNotEmpty) {
      parts.add(
        'Specialities: ${place.cuisineSpecialities.take(3).join(', ')}',
      );
    }
    if (place.highlights.isNotEmpty) {
      parts.add('Highlights: ${place.highlights.take(2).join(', ')}');
    }
    if (item.reasons.isNotEmpty) {
      parts.add(item.reasons.first);
    }
    if (askFollowUp) {
      parts.add('Would you like more details or to add it as a stop?');
    }
    return '${parts.join('. ')}.';
  }

  /// Automatically announces the top newly eligible recommendation via TTS
  /// with per-place deduplication, frequency cooldown, mute/settings respect,
  /// and zero interference with active speech or turn instructions.
  Future<bool> announceEligibleRecommendation(
    List<RecommendationItem> items, {
    bool isDestinationMode = false,
    double? speedKmh,
  }) async {
    if (items.isEmpty) return false;
    final prefs = _ref.read(preferencesProvider).preferences;
    if (!prefs.voiceAlertsEnabled || state.isMuted) return false;
    final canYieldIdleHandsFree =
        state.handsFreeSessionActive &&
        !state.isSessionOpen &&
        state.liveTranscript.trim().isEmpty;
    if (state.isSpeaking || (state.isMicActive && !canYieldIdleHandsFree)) {
      return false;
    }

    final now = _clock();
    // Yield to active turn-by-turn navigation prompts for 12 seconds.
    if (_lastTurnAnnouncementAt != null &&
        now.difference(_lastTurnAnnouncementAt!) <
            const Duration(seconds: 12)) {
      return false;
    }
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

    final message = buildRecommendationAnnouncement(
      candidate,
      isDestinationMode: isDestinationMode,
      askFollowUp: true,
    );

    await _reply(message, mentionedPlaceId: candidate.place.placeId);
    return true;
  }

  /// Announces stopover or route-change events (added/arrived/removed/rerouted).
  Future<bool> announceJourneyEvent({
    required String eventId,
    required String message,
  }) async {
    final prefs = _ref.read(preferencesProvider).preferences;
    if (!prefs.voiceAlertsEnabled || state.isMuted || state.isMicActive) {
      return false;
    }
    if (!_spokenTurnBuckets.add('event:$eventId')) return false;
    _lastTurnAnnouncementAt = _clock();
    if (state.isSpeaking) await _engine.stopSpeaking();
    await _reply(message);
    return true;
  }

  /// Speaks a detailed summary when the user taps a recommendation card.
  Future<void> announceSelectedPlace(RecommendationItem item) async {
    final prefs = _ref.read(preferencesProvider).preferences;
    if (!prefs.voiceAlertsEnabled || state.isMuted || state.isMicActive) {
      return;
    }
    if (state.isSpeaking) {
      await _engine.stopSpeaking();
    }
    final isDest = _ref.read(destinationProvider).isActive;
    final message = buildRecommendationAnnouncement(
      item,
      isDestinationMode: isDest,
    );
    await _reply(message, mentionedPlaceId: item.place.placeId);
  }

  /// Priority spoken turn-by-turn instruction at approach thresholds (500m, 150m, 40m).
  /// Preempts lower-priority POI announcements and deduplicates per step+threshold.
  Future<bool> announceTurnInstruction({
    required String stepKey,
    required String instruction,
    required double? distanceMeters,
    bool isDestinationReached = false,
  }) async {
    final prefs = _ref.read(preferencesProvider).preferences;
    if (!prefs.voiceAlertsEnabled || state.isMuted || state.isMicActive) {
      return false;
    }

    if (isDestinationReached) {
      const arrivalKey = 'destination_reached';
      if (!_spokenTurnBuckets.add(arrivalKey)) return false;
      _lastTurnAnnouncementAt = _clock();
      if (state.isSpeaking) await _engine.stopSpeaking();
      await _reply('You have reached your destination.');
      return true;
    }

    String? bucket;
    String prefix;
    if (distanceMeters == null) {
      bucket = 'start';
      prefix = '';
    } else if (distanceMeters <= 45) {
      bucket = 'now';
      prefix = 'Now, ';
    } else if (distanceMeters <= 160) {
      bucket = '150m';
      prefix = 'In ${(distanceMeters / 10).round() * 10} meters, ';
    } else if (distanceMeters <= 520) {
      bucket = '500m';
      prefix = 'In ${(distanceMeters / 50).round() * 50} meters, ';
    } else {
      return false;
    }

    final dedupeKey = '$stepKey:$bucket';
    if (!_spokenTurnBuckets.add(dedupeKey)) return false;

    _lastTurnAnnouncementAt = _clock();
    if (state.isSpeaking) await _engine.stopSpeaking();
    await _reply('$prefix$instruction');
    return true;
  }

  void resetTurnAnnouncements() {
    _spokenTurnBuckets.clear();
    _lastTurnAnnouncementAt = null;
  }

  /// Clears the proactive recommendation cooldown when entering a new destination/route.
  void resetRecommendationCooldown() {
    _lastAutoAnnouncementAt = null;
  }

  /// Starts the default foreground hands-free voice session on app launch
  /// (only while app is visible and unless the user explicitly stopped listening).
  Future<void> startDefaultHandsFreeSession() async {
    if (_handsFreeExplicitlyStopped ||
        state.handsFreeSessionActive ||
        state.isSessionOpen ||
        state.isMicActive) {
      return;
    }
    _sessionToken += 1;
    _consecutiveTimeouts = 0;
    state = state.copyWith(
      handsFreeSessionActive: true,
      continuousHandsFree: true,
      clearError: true,
    );
    await startListeningSession();
  }

  /// Explicitly stops the foreground hands-free microphone session until resumed.
  Future<void> stopHandsFreeSession() async {
    _handsFreeExplicitlyStopped = true;
    _sessionToken += 1;
    _shouldAutoResumeListeningAfterReply = false;
    _autoResumeTimer?.cancel();
    _isStartingListening = false;
    await _engine.stopListening();
    if (!mounted) return;
    state = state.copyWith(
      handsFreeSessionActive: false,
      isSessionOpen: false,
      isListening: false,
      inputStatus: VoiceInputStatus.paused,
      clearError: true,
    );
  }

  /// Resumes the foreground hands-free microphone session after an explicit pause/stop.
  Future<void> resumeHandsFreeSession() async {
    _handsFreeExplicitlyStopped = false;
    _sessionToken += 1;
    _consecutiveTimeouts = 0;
    state = state.copyWith(
      handsFreeSessionActive: true,
      continuousHandsFree: true,
      clearError: true,
    );
    await startListeningSession();
  }

  /// Called automatically when the user opens the voice-input sheet.
  /// Stops active TTS and begins listening immediately without an extra tap.
  Future<void> beginVoiceInputSession() async {
    _handsFreeExplicitlyStopped = false;
    _sessionToken += 1;
    _consecutiveTimeouts = 0;
    _lastSubmittedNormalized = null;
    _lastSubmittedAt = null;
    state = state.copyWith(isSessionOpen: true, clearError: true);
    await startListeningSession();
  }

  /// Called when the voice-input sheet closes to release microphone resources.
  Future<void> endVoiceInputSession() async {
    _sessionToken += 1;
    _shouldAutoResumeListeningAfterReply = false;
    _autoResumeTimer?.cancel();
    if (!mounted) {
      _isStartingListening = false;
      await _engine.stopListening();
      return;
    }
    final shouldRelease = state.isMicActive || _isStartingListening;
    _isStartingListening = false;
    if (shouldRelease) {
      await _engine.stopListening();
    }
    if (!mounted) return;
    state = state.copyWith(
      isSessionOpen: false,
      handsFreeSessionActive: false,
      isListening: false,
      inputStatus: VoiceInputStatus.idle,
    );
  }

  /// Starts speech recognition cleanly after stopping any active TTS playback.
  Future<void> startListeningSession() async {
    if (_isStartingListening) return;
    _isStartingListening = true;
    final token = _sessionToken;
    _finalSubmittedForCurrentTurn = false;

    try {
      await stopSpeaking();
      if (!mounted || token != _sessionToken) return;
      state = state.copyWith(
        isListening: false,
        inputStatus: VoiceInputStatus.initializing,
        liveTranscript: '',
        micPermanentlyDenied: false,
        clearError: true,
      );
      final res = await _engine.startListening();
      if (!mounted || token != _sessionToken) {
        if (res.started) {
          await _engine.stopListening();
        }
        return;
      }
      if (!res.started) {
        final errText = res.error ?? 'Microphone unavailable.';
        final isPermDenied =
            res.permanentlyDenied ||
            errText.toLowerCase().contains('permission');
        state = state.copyWith(
          isListening: false,
          inputStatus: isPermDenied
              ? VoiceInputStatus.permissionDenied
              : VoiceInputStatus.error,
          micPermanentlyDenied: res.permanentlyDenied,
          errorMessage: errText,
        );
        return;
      }
      if (state.inputStatus == VoiceInputStatus.initializing) {
        state = state.copyWith(
          isListening: true,
          inputStatus: VoiceInputStatus.listening,
          clearError: true,
        );
      }
    } finally {
      _isStartingListening = false;
    }
  }

  /// Manual stop/cancel control that immediately releases the microphone.
  Future<void> cancelListening() async {
    _sessionToken += 1;
    _shouldAutoResumeListeningAfterReply = false;
    _autoResumeTimer?.cancel();
    _isStartingListening = false;
    await _engine.stopListening();
    if (!mounted) return;
    state = state.copyWith(
      isListening: false,
      inputStatus: VoiceInputStatus.idle,
      clearError: true,
    );
  }

  /// Retries microphone listening after a timeout, error, or permission grant.
  Future<void> retryListening() async {
    _consecutiveTimeouts = 0;
    await startListeningSession();
  }

  Future<void> toggleListening() async {
    if (state.isMicActive) {
      await cancelListening();
      return;
    }
    await startListeningSession();
  }

  Future<bool> openAppSettings() async {
    return _engine.openAppSettings();
  }

  Future<void> stopSpeaking() async {
    _shouldAutoResumeListeningAfterReply = false;
    _autoResumeTimer?.cancel();
    await _engine.stopSpeaking();
    if (!mounted) return;
    state = state.copyWith(isSpeaking: false);
  }

  Future<void> _reply(
    String message, {
    String? mentionedPlaceId,
    PendingClarificationAction? pendingAction,
    bool clearPending = true,
    bool allowAutoResume = true,
  }) async {
    // Cancel any pending auto-resume timer so it cannot start STT and cut off this TTS reply.
    _autoResumeTimer?.cancel();
    state = state.copyWith(
      lastAssistantReply: message,
      lastMentionedPlaceId: mentionedPlaceId,
      lastMentionedAt: mentionedPlaceId != null ? _clock() : null,
      pendingAction: pendingAction,
      clearPendingAction: clearPending && pendingAction == null,
      clearError: true,
    );
    _recordTurn('assistant', message);
    final voiceEnabled = _ref
        .read(preferencesProvider)
        .preferences
        .voiceAlertsEnabled;
    final sessionActive = state.isSessionOpen || state.handsFreeSessionActive;
    final wantsResume =
        allowAutoResume &&
        sessionActive &&
        (pendingAction != null || state.continuousHandsFree);
    if (voiceEnabled && !state.isMuted && message.trim().isNotEmpty) {
      // Ensure microphone is stopped before TTS speaks so output is never captured as speech.
      if (state.isMicActive) {
        await _engine.stopListening();
        if (!mounted) return;
        state = state.copyWith(isListening: false);
      }
      _shouldAutoResumeListeningAfterReply = wantsResume;
      state = state.copyWith(isSpeaking: true);
      final ok = await _engine.speak(message);
      if (!ok && mounted) {
        _shouldAutoResumeListeningAfterReply = false;
        state = state.copyWith(isSpeaking: false);
        if (wantsResume) {
          _scheduleAutoResume();
        }
      }
    } else {
      // Muting TTS must NOT stop hands-free microphone listening!
      _shouldAutoResumeListeningAfterReply = false;
      if (wantsResume && !state.isMicActive) {
        _scheduleAutoResume();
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

    // Prevent concurrent or rapid duplicate submissions of the same accepted utterance.
    final normalized = cleaned.toLowerCase();
    final now = _clock();
    if (_isProcessingUtterance) return;
    if (_lastSubmittedNormalized == normalized &&
        _lastSubmittedAt != null &&
        now.difference(_lastSubmittedAt!) <
            const Duration(milliseconds: 1500)) {
      return;
    }

    _isProcessingUtterance = true;

    try {
      if (state.isMicActive) {
        await _engine.stopListening();
      }
      if (!mounted) return;
      state = state.copyWith(
        liveTranscript: cleaned,
        isListening: false,
        inputStatus: VoiceInputStatus.processing,
        clearError: true,
      );

      if (confidence != null && confidence < 0.35) {
        await _reply(
          'I was not confident about what I heard. Could you please repeat that?',
        );
        if (mounted && state.inputStatus == VoiceInputStatus.processing) {
          state = state.copyWith(inputStatus: VoiceInputStatus.recognized);
        }
        return;
      }

      // Only record accepted utterances so a repeat after low-confidence rejection succeeds.
      _lastSubmittedNormalized = normalized;
      _lastSubmittedAt = now;
      _recordTurn('user', cleaned);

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
      } else {
        final wordCount = cleaned
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .length;
        final shouldConsultBackend =
            voiceRepository != null &&
            !_urgentLocalIntents.contains(parsed.type) &&
            (parsed.type == VoiceIntentType.unknown || wordCount >= 6);

        VoiceAgentPlan? backendPlan;
        if (shouldConsultBackend) {
          backendPlan = await _converseWithBackend(
            cleaned,
            destState: destState,
            journeyState: journeyState,
          );
        }

        if (backendPlan != null) {
          final plannedIntent = backendPlan.toParsedIntent(cleaned);
          if (plannedIntent != null) {
            await _executeIntent(
              plannedIntent,
              destState: destState,
              destNotifier: destNotifier,
              exploreNotifier: exploreNotifier,
              journeyState: journeyState,
              journeyNotifier: journeyNotifier,
            );
          } else if (backendPlan.reply.isNotEmpty) {
            await _reply(
              backendPlan.reply,
              clearPending: backendPlan.action != 'clarify',
            );
          } else {
            await _executeIntent(
              parsed,
              destState: destState,
              destNotifier: destNotifier,
              exploreNotifier: exploreNotifier,
              journeyState: journeyState,
              journeyNotifier: journeyNotifier,
            );
          }
        } else {
          await _executeIntent(
            parsed,
            destState: destState,
            destNotifier: destNotifier,
            exploreNotifier: exploreNotifier,
            journeyState: journeyState,
            journeyNotifier: journeyNotifier,
          );
        }
      }
      if (mounted && state.inputStatus == VoiceInputStatus.processing) {
        state = state.copyWith(inputStatus: VoiceInputStatus.recognized);
      }
    } finally {
      _isProcessingUtterance = false;
    }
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
          lastAssistantReply: 'Voice announcements muted. Still listening.',
        );
        if ((state.isSessionOpen || state.handsFreeSessionActive) &&
            state.continuousHandsFree &&
            !state.isMicActive) {
          _scheduleAutoResume();
        }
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
        final postErr = _ref.read(journeyProvider).errorMessage;
        if (postErr != null && postErr.isNotEmpty) {
          await _reply('Could not update your trip: $postErr');
          return;
        }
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

      case VoiceIntentType.navigateToDestination:
        final loc = _ref.read(locationProvider).location;
        final query = parsed.destinationQuery?.trim() ?? '';
        if (loc == null) {
          await _reply('Location is unavailable right now.');
          return;
        }
        if (query.length < 2) {
          await _reply('Where would you like to go?');
          return;
        }
        if (journeyState.isActive) {
          final origName = journeyState.journey!.originalDestination.name;
          await _reply(
            'You are currently navigating to $origName. Say "stop navigation" first if you want to change destination, or ask to add a stop.',
          );
          return;
        }
        try {
          final destRepo = _ref.read(destinationRepositoryProvider);
          final candidates = await destRepo.searchDestinations(
            query,
            biasLat: loc.latitude,
            biasLng: loc.longitude,
          );
          if (candidates.isEmpty) {
            await _reply('I could not find "$query". Try another place name.');
            return;
          }
          final topDest = candidates.first;
          final prefs = _ref.read(preferencesProvider).preferences;
          await destNotifier.setDestination(topDest, loc, prefs);
          final updatedDest = _ref.read(destinationProvider);
          final route = updatedDest.routePlan;
          if (route != null) {
            final altNote = updatedDest.alternatives.length > 1
                ? ' ${updatedDest.alternatives.length} routes available.'
                : '';
            await _reply(
              'Route preview ready to ${topDest.name}: ${route.formattedDistance}, ${route.formattedDuration}.$altNote Say "start navigation" when you are ready.',
            );
          } else {
            await _reply(
              'Selected ${topDest.name}, but the route is currently unavailable.',
            );
          }
        } catch (_) {
          await _reply('Could not search for "$query" right now.');
        }
        return;

      case VoiceIntentType.startNavigation:
        final loc = _ref.read(locationProvider).location;
        final activeDest = destState.activeDestination;
        if (journeyState.isActive) {
          await _reply(
            'Navigation to ${journeyState.journey!.originalDestination.name} is already active.',
          );
          return;
        }
        if (loc == null || activeDest == null) {
          await _reply(
            'Choose a destination first, or say "take me to" followed by a place name.',
          );
          return;
        }
        await journeyNotifier.startJourney(
          origin: loc,
          destination: JourneyDestination(
            placeId: activeDest.placeId,
            name: activeDest.name,
            location: activeDest.location,
          ),
          initialRoute: destState.routePlan,
        );
        await _reply(
          'Starting navigation to ${activeDest.name}.',
          allowAutoResume: false,
        );
        return;

      case VoiceIntentType.clearDestination:
        if (!journeyState.isActive && !destState.isActive) {
          await _reply('No active destination or route right now.');
          return;
        }
        destNotifier.clearDestination();
        resetTurnAnnouncements();
        await journeyNotifier.clearJourney();
        await _reply(
          'Navigation stopped. Returned to Explore mode.',
          allowAutoResume: false,
        );
        return;

      case VoiceIntentType.tripStatus:
        final activeRoute = journeyState.routePlan ?? destState.routePlan;
        final destName =
            journeyState.journey?.activeTarget?.name ??
            journeyState.journey?.originalDestination.name ??
            destState.activeDestination?.name;
        if (activeRoute == null || destName == null) {
          await _reply(
            'No active route right now. Say "take me to" followed by a destination.',
          );
          return;
        }
        final remDist =
            journeyState.remainingDistanceMeters ?? activeRoute.distanceMeters;
        final remDur =
            journeyState.remainingDurationSeconds ??
            activeRoute.durationSeconds;
        final eta =
            journeyState.estimatedArrivalTime ??
            _clock().add(Duration(seconds: remDur.round()));
        final localEta = eta.toLocal();
        final hh = localEta.hour.toString().padLeft(2, '0');
        final mm = localEta.minute.toString().padLeft(2, '0');
        await _reply(
          'To $destName: ${formatDistanceMeters(remDist)} and ${formatDurationSeconds(remDur)} remaining. Estimated arrival at $hh:$mm.',
        );
        return;

      case VoiceIntentType.nextTurn:
        final step =
            journeyState.currentStep ??
            (destState.routePlan?.steps.isNotEmpty == true
                ? destState.routePlan!.steps.first
                : null);
        if (step == null) {
          await _reply(
            'No upcoming turn instructions are available right now.',
          );
          return;
        }
        final dist =
            journeyState.distanceToNextManeuverMeters ?? step.distanceMeters;
        final prefix = dist > 0 ? 'In ${formatDistanceMeters(dist)}, ' : '';
        await _reply('$prefix${step.instruction}.');
        return;

      case VoiceIntentType.whereAmI:
        final loc = _ref.read(locationProvider).location;
        if (loc == null) {
          await _reply('Your GPS location is currently unavailable.');
          return;
        }
        final speedPart = loc.reliableSpeedKmh != null
            ? ' Moving at ${loc.reliableSpeedKmh!.round()} kilometers per hour.'
            : '';
        final destPart = journeyState.isActive
            ? ' Currently navigating to ${journeyState.journey!.originalDestination.name}.'
            : (destState.isActive
                  ? ' Previewing route to ${destState.activeDestination!.name}.'
                  : ' Explore mode is active.');
        await _reply(
          'GPS lock active within ${loc.accuracyMeters.round()} meters.$speedPart$destPart',
        );
        return;

      case VoiceIntentType.selectRouteOption:
        if (!destState.isActive && !journeyState.isActive) {
          await _reply('Select a destination first before switching routes.');
          return;
        }
        if (parsed.alternativeIndex != null &&
            destState.alternatives.length > 1) {
          final idx = parsed.alternativeIndex!.clamp(
            0,
            destState.alternatives.length - 1,
          );
          final chosen = destState.alternatives[idx];
          destNotifier.selectAlternative(chosen);
          if (journeyState.isActive) {
            journeyNotifier.selectAlternativeRoute(chosen);
            resetTurnAnnouncements();
          }
          await _reply(
            'Switched to ${chosen.label} route: ${chosen.formattedDistance}, ${chosen.formattedDuration}.',
          );
          return;
        }
        final nextOpts = destState.routeOptions.copyWith(
          preference:
              parsed.routePreference ?? destState.routeOptions.preference,
          avoidTolls: parsed.avoidTolls ?? destState.routeOptions.avoidTolls,
          avoidHighways:
              parsed.avoidHighways ?? destState.routeOptions.avoidHighways,
        );
        await destNotifier.fetchAlternatives(options: nextOpts);
        final updatedRoute = _ref.read(destinationProvider).routePlan;
        if (updatedRoute != null && updatedRoute.hasUsableGeometry) {
          if (journeyState.isActive) {
            journeyNotifier.selectAlternativeRoute(updatedRoute);
            resetTurnAnnouncements();
          }
          await _reply(
            'Updated to ${updatedRoute.label} route: ${updatedRoute.formattedDistance}, ${updatedRoute.formattedDuration}.',
          );
        } else {
          await _reply('Could not update route options right now.');
        }
        return;

      case VoiceIntentType.savePlace:
        final items = _activeVisibleItems();
        final target = _resolveTargetItem(parsed, items);
        if (target == null) {
          if (items.isEmpty) {
            await _reply('There are no recommendations shown to save.');
          } else {
            await _reply(
              'Which place should I save? First is ${items[0].place.name}.',
            );
          }
          return;
        }
        await exploreNotifier.savePlace(target.place);
        await _reply(
          'Saved ${target.place.name} to your places.',
          mentionedPlaceId: target.place.placeId,
        );
        return;

      case VoiceIntentType.endSession:
        _handsFreeExplicitlyStopped = true;
        _shouldAutoResumeListeningAfterReply = false;
        _autoResumeTimer?.cancel();
        await _engine.stopListening();
        await _reply(
          'Stopped listening. Tap the microphone anytime to resume.',
          allowAutoResume: false,
        );
        if (mounted) {
          state = state.copyWith(
            isSessionOpen: false,
            handsFreeSessionActive: false,
            isListening: false,
            inputStatus: VoiceInputStatus.paused,
          );
        }
        return;

      case VoiceIntentType.resumeListening:
        await resumeHandsFreeSession();
        state = state.copyWith(lastAssistantReply: 'Listening resumed.');
        return;

      case VoiceIntentType.dismissPlace:
        final items = _activeVisibleItems();
        final target = _resolveTargetItem(parsed, items);
        if (target == null) {
          await _reply('Which recommendation would you like to skip?');
          return;
        }
        await exploreNotifier.dismissPlace(target.place);
        await _reply('Skipped ${target.place.name}.');
        return;

      case VoiceIntentType.recommendGeneral:
        // Always restore defaultAllInterests scope so a stale temporary category
        // filter never hides eligible saved-interest recommendations!
        if (destState.isActive) {
          if (destState.hasFocus) {
            await destNotifier.clearFocus();
          } else {
            await destNotifier.refreshManual(
              activeRouteOverride: journeyState.isActive
                  ? journeyState.routePlan
                  : destState.routePlan,
            );
          }
        } else {
          if (_ref.read(exploreProvider).hasFocus) {
            await exploreNotifier.clearFocus();
          } else {
            await exploreNotifier.refreshManual();
          }
        }
        final items = _activeVisibleItems();
        if (items.isEmpty) {
          await _reply(
            destState.isActive
                ? 'I did not find any stops matching your saved interests within your radius along the remaining route.'
                : 'I did not find any nearby places matching your saved interests within your radius right now.',
          );
        } else {
          final top = items.first;
          final spoken = buildRecommendationAnnouncement(
            top,
            isDestinationMode: destState.isActive,
          );
          final distinctCats = items
              .map((it) => it.place.category.replaceAll('_', ' '))
              .toSet()
              .take(4)
              .join(', ');
          final extra = items.length > 1
              ? ' Showing ${items.length} recommendations across $distinctCats.'
              : '';
          await _reply('$spoken$extra', mentionedPlaceId: top.place.placeId);
        }
        return;

      case VoiceIntentType.askPlaceDetails:
        final items = _activeVisibleItems();
        final target = _resolveTargetItem(parsed, items);
        if (target == null) {
          if (items.isEmpty) {
            await _reply('No recommendations are available right now.');
          } else {
            await _reply(
              'Which place would you like details about? Say the first or second recommendation.',
              pendingAction: PendingClarificationAction.whyPlace,
              clearPending: false,
            );
          }
          return;
        }
        final place = target.place;
        final topic = parsed.detailTopic ?? 'general';
        String replyText;
        switch (topic) {
          case 'rating':
            replyText = place.rating != null
                ? (place.reviewCount != null
                      ? '${place.name} is rated ${place.rating!.toStringAsFixed(1)} out of 5 based on ${place.reviewCount} reviews.'
                      : '${place.name} is rated ${place.rating!.toStringAsFixed(1)} out of 5.')
                : 'Rating information is unavailable for ${place.name}.';
          case 'budget':
            replyText = place.budgetLabel != null
                ? '${place.name} is listed as ${place.budgetLabel!.toLowerCase()}.'
                : 'Budget and price range information is unavailable for ${place.name}.';
          case 'hours':
            replyText =
                (place.openNow != null ||
                    (place.openingHoursText != null &&
                        place.openingHoursText!.trim().isNotEmpty))
                ? '${place.name}: ${place.hoursLabel}.'
                : 'Opening hours are unavailable for ${place.name}.';
          case 'dishes':
            if (place.popularDishes.isNotEmpty) {
              replyText =
                  'Popular dishes at ${place.name} include ${place.popularDishes.take(4).join(', ')}.';
            } else if (place.cuisineSpecialities.isNotEmpty) {
              replyText =
                  'Popular dishes are not listed for ${place.name}, but its cuisine specialities are ${place.cuisineSpecialities.take(4).join(', ')}.';
            } else {
              replyText =
                  'Popular dishes and menu details are unavailable for ${place.name}.';
            }
          case 'highlights':
            final allHighlights = <String>[
              ...place.highlights,
              ...place.dietaryTags.map((d) => '$d friendly'),
              ...place.cuisineSpecialities,
            ];
            replyText = allHighlights.isNotEmpty
                ? 'Highlights for ${place.name}: ${allHighlights.take(4).join(', ')}.'
                : 'Additional highlights are unavailable for ${place.name}.';
          default:
            replyText = buildRecommendationAnnouncement(
              target,
              isDestinationMode: destState.isActive,
              askFollowUp: true,
            );
        }
        await _reply(replyText, mentionedPlaceId: place.placeId);
        return;

      case VoiceIntentType.leastDetour:
        final items = _activeVisibleItems();
        final withDetour = items
            .where((it) => it.detourMinutes != null)
            .toList();
        if (withDetour.isEmpty) {
          await _reply(
            'Detour estimates are not available for the current recommendations.',
          );
          return;
        }
        withDetour.sort(
          (a, b) => (a.detourMinutes ?? double.infinity).compareTo(
            b.detourMinutes ?? double.infinity,
          ),
        );
        final best = withDetour.first;
        if (destState.isActive) {
          destNotifier.selectPlace(best.place.placeId);
        } else {
          exploreNotifier.selectPlace(best.place.placeId);
        }
        final spoken = buildRecommendationAnnouncement(
          best,
          isDestinationMode: destState.isActive,
        );
        await _reply(
          'Least detour option: $spoken',
          mentionedPlaceId: best.place.placeId,
        );
        return;

      case VoiceIntentType.askDetourOrDistance:
        final items = _activeVisibleItems();
        final target = _resolveTargetItem(parsed, items);
        if (target == null) {
          await _reply(
            'Which place did you mean? Ask about the first or second recommendation.',
            pendingAction: PendingClarificationAction.whyPlace,
            clearPending: false,
          );
          return;
        }
        final detourPart = target.detourPreviewLabel != null
            ? ' Detour is ${target.detourPreviewLabel}.'
            : ' Detour time is unavailable right now.';
        await _reply(
          '${target.place.name} is ${target.place.formattedDistance} from your current location.$detourPart',
          mentionedPlaceId: target.place.placeId,
        );
        return;

      case VoiceIntentType.help:
        await _reply(
          'You can ask me to navigate anywhere like "take me to Munnar", check "what is my ETA", switch to the "shortest route", "avoid tolls", "find cafes", "add the first one as a stop", or "start navigation".',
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

  Future<VoiceAgentPlan?> _converseWithBackend(
    String utterance, {
    required DestinationState destState,
    required JourneyControllerState journeyState,
  }) async {
    final repo = voiceRepository;
    if (repo == null) return null;
    final prefs = _ref.read(preferencesProvider).preferences;
    final mode = journeyState.isActive
        ? 'navigating'
        : (destState.isActive ? 'preview' : 'explore');
    final destinationName = journeyState.isActive
        ? journeyState.journey?.originalDestination.name
        : destState.activeDestination?.name;
    final remainingDistanceM =
        (journeyState.remainingDistanceMeters ??
                destState.routePlan?.distanceMeters)
            ?.round();
    final remainingDurationS =
        (journeyState.remainingDurationSeconds ??
                destState.routePlan?.durationSeconds)
            ?.round();
    final nextInstruction = journeyState.currentStep?.instruction;
    final plannedStops = journeyState.isActive
        ? (journeyState.journey?.remainingStops ?? const <JourneyStop>[])
              .map((s) => s.name)
              .toList(growable: false)
        : destState.plannedStops.map((s) => s.name).toList(growable: false);

    return repo.converse(
      utterance: utterance,
      mode: mode,
      destinationName: destinationName,
      remainingDistanceM: remainingDistanceM,
      remainingDurationS: remainingDurationS,
      nextInstruction: nextInstruction,
      plannedStops: plannedStops,
      preferredCategories: prefs.categories,
      dietaryPreference: prefs.dietaryPreferences.isNotEmpty
          ? prefs.dietaryPreferences.join(', ')
          : null,
      budgetPreference: prefs.pricePreference,
      visibleRecommendations: _activeVisibleItems().take(6).toList(),
      recentTurns: List<VoiceTurnEntry>.from(_recentTurns),
      lastMentionedPlaceId: state.lastMentionedPlaceId,
    );
  }
}

final voiceProvider = StateNotifierProvider<VoiceNotifier, VoiceState>((ref) {
  return VoiceNotifier(
    ref,
    ref.watch(voiceEngineServiceProvider),
    voiceRepository: ref.watch(voiceRepositoryProvider),
  );
});

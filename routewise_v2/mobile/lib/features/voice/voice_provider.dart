import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../map/widgets/map_overlay_builder.dart';
import '../travel/travel_models.dart';
import '../travel/travel_providers.dart';
import 'voice_intent_parser.dart';

enum VoiceStatus { idle, listening, speaking, awaitingConfirmation, error }

enum PendingVoiceActionType { addStop, skipStop, removeStop }

class PendingVoiceAction {
  const PendingVoiceAction({
    required this.type,
    required this.prompt,
    this.recommendation,
    this.stopId,
  });

  final PendingVoiceActionType type;
  final String prompt;
  final RecommendationItemModel? recommendation;
  final String? stopId;
}

class VoiceState {
  const VoiceState({
    this.status = VoiceStatus.idle,
    this.transcript = '',
    this.assistantReply = '',
    this.pendingAction,
    this.isMuted = false,
    this.errorMessage,
    this.announcedPlaceIds = const {},
  });

  final VoiceStatus status;
  final String transcript;
  final String assistantReply;
  final PendingVoiceAction? pendingAction;
  final bool isMuted;
  final String? errorMessage;
  final Set<String> announcedPlaceIds;

  bool get isListening => status == VoiceStatus.listening;
  bool get isSpeaking => status == VoiceStatus.speaking;

  VoiceState copyWith({
    VoiceStatus? status,
    String? transcript,
    String? assistantReply,
    PendingVoiceAction? pendingAction,
    bool clearPendingAction = false,
    bool? isMuted,
    String? errorMessage,
    bool clearError = false,
    Set<String>? announcedPlaceIds,
  }) {
    return VoiceState(
      status: status ?? this.status,
      transcript: transcript ?? this.transcript,
      assistantReply: assistantReply ?? this.assistantReply,
      pendingAction: clearPendingAction
          ? null
          : (pendingAction ?? this.pendingAction),
      isMuted: isMuted ?? this.isMuted,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      announcedPlaceIds: announcedPlaceIds ?? this.announcedPlaceIds,
    );
  }
}

/// Platform-agnostic voice hardware bridge (Android MethodChannel in prod, fake in tests).
abstract interface class VoicePlatformAdapter {
  void bindCallbacks({
    required void Function(String text, bool isFinal) onTranscript,
    required void Function(bool listening) onListeningChanged,
    required void Function() onSpeechFinished,
    required void Function(String message) onError,
  });
  Future<bool> requestMicPermission();
  Future<void> startListening();
  Future<void> stopListening();
  Future<bool> speak(String text);
  Future<void> stopSpeaking();
}

class MethodChannelVoiceAdapter implements VoicePlatformAdapter {
  MethodChannelVoiceAdapter()
    : _channel = const MethodChannel('routewise_v2/voice');

  final MethodChannel _channel;

  @override
  void bindCallbacks({
    required void Function(String text, bool isFinal) onTranscript,
    required void Function(bool listening) onListeningChanged,
    required void Function() onSpeechFinished,
    required void Function(String message) onError,
  }) {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map<dynamic, dynamic>? ?? const {};
      switch (call.method) {
        case 'onTranscript':
          onTranscript(
            (args['text'] as String?) ?? '',
            (args['final'] as bool?) ?? true,
          );
        case 'onListeningState':
          onListeningChanged((args['listening'] as bool?) ?? false);
        case 'onSpeechFinished':
          onSpeechFinished();
        case 'onListeningError':
          onError('Could not recognize speech. Tap the mic or type a command.');
      }
    });
  }

  @override
  Future<bool> requestMicPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestMicPermission');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> startListening() async {
    await _channel.invokeMethod<void>('startListening');
  }

  @override
  Future<void> stopListening() async {
    try {
      await _channel.invokeMethod<void>('stopListening');
    } catch (_) {}
  }

  @override
  Future<bool> speak(String text) async {
    try {
      final started = await _channel.invokeMethod<bool>('speak', {
        'text': text,
      });
      return started ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _channel.invokeMethod<void>('stopSpeaking');
    } catch (_) {}
  }
}

final voicePlatformAdapterProvider = Provider<VoicePlatformAdapter>(
  (ref) => MethodChannelVoiceAdapter(),
);

class VoiceController extends Notifier<VoiceState> {
  @override
  VoiceState build() {
    final adapter = ref.watch(voicePlatformAdapterProvider);
    adapter.bindCallbacks(
      onTranscript: (text, isFinal) {
        state = state.copyWith(transcript: text, clearError: true);
        if (isFinal && text.trim().isNotEmpty) {
          handleCommand(text);
        }
      },
      onListeningChanged: (listening) {
        if (listening) {
          state = state.copyWith(
            status: VoiceStatus.listening,
            clearError: true,
          );
        } else if (state.status == VoiceStatus.listening) {
          state = state.copyWith(status: VoiceStatus.idle);
        }
      },
      onSpeechFinished: () {
        if (state.status == VoiceStatus.speaking) {
          state = state.copyWith(
            status: state.pendingAction != null
                ? VoiceStatus.awaitingConfirmation
                : VoiceStatus.idle,
          );
        }
      },
      onError: (msg) {
        state = state.copyWith(status: VoiceStatus.error, errorMessage: msg);
      },
    );
    return const VoiceState();
  }

  Future<void> startPushToTalk() async {
    final adapter = ref.read(voicePlatformAdapterProvider);
    await adapter.stopSpeaking();
    final granted = await adapter.requestMicPermission();
    if (!granted) {
      state = state.copyWith(
        status: VoiceStatus.error,
        errorMessage:
            'Microphone permission denied. You can still type commands below.',
      );
      return;
    }
    try {
      state = state.copyWith(
        status: VoiceStatus.listening,
        transcript: '',
        clearError: true,
      );
      await adapter.startListening();
    } catch (_) {
      state = state.copyWith(
        status: VoiceStatus.error,
        errorMessage: 'Speech recognition is unavailable on this device. Use text input below.',
      );
    }
  }

  Future<void> stopListening() async {
    await ref.read(voicePlatformAdapterProvider).stopListening();
    if (state.status == VoiceStatus.listening) {
      state = state.copyWith(status: VoiceStatus.idle);
    }
  }

  Future<void> stopSpeaking() async {
    await ref.read(voicePlatformAdapterProvider).stopSpeaking();
    state = state.copyWith(
      status: state.pendingAction != null
          ? VoiceStatus.awaitingConfirmation
          : VoiceStatus.idle,
    );
  }

  void toggleMute() {
    final nextMuted = !state.isMuted;
    if (nextMuted) {
      ref.read(voicePlatformAdapterProvider).stopSpeaking();
    }
    state = state.copyWith(isMuted: nextMuted);
  }

  /// Proactive announcement gate (Mode A): only announces eligible top picks once.
  Future<void> maybeAnnounceProactively(TravelSessionState session) async {
    if (state.isMuted ||
        state.isListening ||
        state.isSpeaking ||
        state.pendingAction != null) {
      return;
    }
    final prefs = ref.read(preferencesProvider).valueOrNull;
    if (prefs != null && !prefs.proactiveVoiceEnabled) {
      return;
    }
    final best = session.bestRecommendation;
    if (best == null || !best.eligibleForAnnouncement) {
      return;
    }
    if (state.announcedPlaceIds.contains(best.place.placeId)) {
      return;
    }

    final updatedIds = {...state.announcedPlaceIds, best.place.placeId};
    state = state.copyWith(announcedPlaceIds: updatedIds);

    final phrasing = session.mode == SessionMode.explore
        ? '${best.place.name} is nearby. ${best.explanation}.'
        : '${best.place.name} is along your route. ${best.explanation}. Say add this place as a stop if you want to include it.';
    await _speakReply(phrasing);
  }

  /// Processes a spoken or typed command through the deterministic intent parser.
  Future<void> handleCommand(String utterance) async {
    final clean = utterance.trim();
    if (clean.isEmpty) return;

    state = state.copyWith(transcript: clean, clearError: true);
    final intent = VoiceIntentParser.parse(clean);
    final session = ref.read(travelSessionProvider);
    final sessionCtrl = ref.read(travelSessionProvider.notifier);

    switch (intent.type) {
      case VoiceIntentType.stopSpeaking:
        await stopSpeaking();
        state = state.copyWith(assistantReply: 'Voice playback stopped.');
        return;

      case VoiceIntentType.confirmYes:
        await confirmPendingAction();
        return;

      case VoiceIntentType.confirmNo:
        cancelPendingAction();
        await _speakReply('Cancelled. Your journey was not changed.');
        return;

      case VoiceIntentType.findCategory:
        await sessionCtrl.refreshRecommendations(
          focusCategory: intent.category,
          dietaryFilter: intent.dietaryFilter,
          clearDietaryFilter: intent.dietaryFilter == null,
        );
        final updated = ref.read(travelSessionProvider);
        if (updated.recommendations.isEmpty) {
          await _speakReply(
            'I could not find matching ${intent.category ?? 'places'} right now.',
          );
        } else {
          final top = updated.recommendations.first;
          await _speakReply(
            'Top match: ${top.place.name}. ${top.explanation}.',
          );
        }
        return;

      case VoiceIntentType.showOtherRecommendations:
        await sessionCtrl.refreshRecommendations(
          clearFocusCategory: true,
          clearDietaryFilter: true,
        );
        final updated = ref.read(travelSessionProvider);
        if (updated.recommendations.isEmpty) {
          await _speakReply('No recommendations are available right now.');
        } else {
          final names = updated.recommendations
              .take(3)
              .map((r) => r.place.name)
              .join(', ');
          await _speakReply('Here are your top options: $names.');
        }
        return;

      case VoiceIntentType.askDistance:
        final target =
            session.selectedRecommendation ??
            session.bestRecommendation ??
            (session.recommendations.isNotEmpty
                ? session.recommendations.first
                : null);
        if (target == null) {
          await _speakReply(
            'Select or search a place first to check distance.',
          );
          return;
        }
        final parts = <String>[];
        if (target.gpsDistanceMeters != null) {
          parts.add(
            '${MapOverlayBuilder.formatDistance(target.gpsDistanceMeters!)} from your location',
          );
        }
        if (target.detourDurationSeconds != null) {
          final mins = (target.detourDurationSeconds! / 60).round().clamp(
            1,
            999,
          );
          parts.add('adds about $mins minutes detour');
        }
        await _speakReply(
          parts.isEmpty
              ? 'Distance information for ${target.place.name} is currently unavailable.'
              : '${target.place.name} is ${parts.join(' and ')}.',
        );
        return;

      case VoiceIntentType.addStop:
        final target =
            session.selectedRecommendation ??
            session.bestRecommendation ??
            (session.recommendations.isNotEmpty
                ? session.recommendations.first
                : null);
        if (target == null) {
          await _speakReply('There is no recommended place selected to add.');
          return;
        }
        // Rule R12: NEVER mutate journey without explicit user confirmation!
        final detourInfo = target.detourDurationSeconds != null
            ? ' (adds ${(target.detourDurationSeconds! / 60).round().clamp(1, 999)} min)'
            : '';
        final prompt =
            'Confirm adding ${target.place.name}$detourInfo as a stop? Your original destination will be preserved.';
        state = state.copyWith(
          status: VoiceStatus.awaitingConfirmation,
          pendingAction: PendingVoiceAction(
            type: PendingVoiceActionType.addStop,
            prompt: prompt,
            recommendation: target,
          ),
        );
        await _speakReply(prompt);
        return;

      case VoiceIntentType.skipStop:
      case VoiceIntentType.removeStop:
        final journey = session.activeJourney;
        final pendingStop = journey?.stops
            .where((s) => s.status == 'pending')
            .firstOrNull;
        if (pendingStop == null) {
          await _speakReply('You have no pending intermediate stops.');
          return;
        }
        final isSkip = intent.type == VoiceIntentType.skipStop;
        final prompt =
            'Confirm ${isSkip ? 'skipping' : 'removing'} ${pendingStop.name} and continuing to ${journey!.originalDestination.name}?';
        state = state.copyWith(
          status: VoiceStatus.awaitingConfirmation,
          pendingAction: PendingVoiceAction(
            type: isSkip
                ? PendingVoiceActionType.skipStop
                : PendingVoiceActionType.removeStop,
            prompt: prompt,
            stopId: pendingStop.id,
          ),
        );
        await _speakReply(prompt);
        return;

      case VoiceIntentType.continueToDestination:
        final journey = session.activeJourney;
        if (journey == null) {
          await _speakReply('No active destination journey is running.');
          return;
        }
        await _speakReply(
          'Continuing toward ${journey.originalDestination.name}.',
        );
        return;

      case VoiceIntentType.unknown:
        await _speakReply(
          'Try saying: Find restaurants nearby, Show fuel stations, How far is this place, or Add this place as a stop.',
        );
    }
  }

  /// Executes a pending consequential action ONLY after explicit confirmation.
  Future<void> confirmPendingAction() async {
    final pending = state.pendingAction;
    if (pending == null) return;
    state = state.copyWith(clearPendingAction: true, status: VoiceStatus.idle);

    final sessionCtrl = ref.read(travelSessionProvider.notifier);
    switch (pending.type) {
      case PendingVoiceActionType.addStop:
        final rec = pending.recommendation;
        if (rec == null) return;
        final session = ref.read(travelSessionProvider);
        if (session.mode == SessionMode.explore) {
          await sessionCtrl.previewDestination(rec.place);
          await _speakReply('Showing route preview to ${rec.place.name}.');
        } else {
          await sessionCtrl.addConfirmedStopToActiveJourney(
            rec.place,
            rec.canonicalCategory,
          );
          await _speakReply(
            'Added ${rec.place.name} as a stop. Your original destination is preserved.',
          );
        }
      case PendingVoiceActionType.skipStop:
        if (pending.stopId != null) {
          await sessionCtrl.skipActiveStop(pending.stopId!);
          await _speakReply('Stop skipped. Continuing along your journey.');
        }
      case PendingVoiceActionType.removeStop:
        if (pending.stopId != null) {
          await sessionCtrl.removeActiveStop(pending.stopId!);
          await _speakReply('Stop removed. Route updated.');
        }
    }
  }

  void cancelPendingAction() {
    state = state.copyWith(
      clearPendingAction: true,
      status: VoiceStatus.idle,
      assistantReply: 'Action cancelled.',
    );
  }

  Future<void> _speakReply(String text) async {
    state = state.copyWith(assistantReply: text);
    if (state.isMuted) return;
    state = state.copyWith(status: VoiceStatus.speaking);
    final started = await ref.read(voicePlatformAdapterProvider).speak(text);
    if (!started) {
      state = state.copyWith(
        status: state.pendingAction != null
            ? VoiceStatus.awaitingConfirmation
            : VoiceStatus.idle,
      );
    }
  }
}

final voiceProvider = NotifierProvider<VoiceController, VoiceState>(
  VoiceController.new,
);

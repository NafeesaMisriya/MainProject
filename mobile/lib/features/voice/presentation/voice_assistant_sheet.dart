import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/features/voice/providers/voice_provider.dart';

/// Two-way voice assistant sheet that automatically starts listening when opened,
/// displays explicit speech-recognition states, coordinates with TTS, and releases
/// microphone resources on close (Rule 4 — no always-listening in background).
class VoiceAssistantSheet extends ConsumerStatefulWidget {
  const VoiceAssistantSheet({super.key});

  @override
  ConsumerState<VoiceAssistantSheet> createState() =>
      _VoiceAssistantSheetState();
}

class _VoiceAssistantSheetState extends ConsumerState<VoiceAssistantSheet> {
  final TextEditingController _textController = TextEditingController();
  late final VoiceNotifier _voiceNotifier;

  static const _quickPrompts = <String>[
    'Take me to Kochi',
    'What is my ETA?',
    'Shortest route',
    'Find cafes',
    'Something closer',
    'Add the first one as a stop',
  ];

  @override
  void initState() {
    super.initState();
    _voiceNotifier = ref.read(voiceProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _voiceNotifier.beginVoiceInputSession();
      }
    });
  }

  @override
  void dispose() {
    Future.microtask(_voiceNotifier.endVoiceInputSession);
    _textController.dispose();
    super.dispose();
  }

  void _submitTyped() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    _voiceNotifier.submitUtterance(text);
  }

  String _statusLabel(VoiceState voiceState) {
    switch (voiceState.inputStatus) {
      case VoiceInputStatus.initializing:
        return 'Initialising microphone...';
      case VoiceInputStatus.listening:
        return 'Listening...';
      case VoiceInputStatus.speechDetected:
        return 'Speech detected...';
      case VoiceInputStatus.processing:
        return 'Processing...';
      case VoiceInputStatus.speaking:
        return 'Speaking...';
      case VoiceInputStatus.paused:
        return 'Paused — tap Speak to continue';
      case VoiceInputStatus.recognized:
        return 'Recognised text';
      case VoiceInputStatus.timeout:
        return 'No speech detected';
      case VoiceInputStatus.permissionDenied:
        return 'Microphone permission denied';
      case VoiceInputStatus.error:
        return 'Recognition error';
      case VoiceInputStatus.idle:
        return 'RouteWise Voice Assistant';
    }
  }

  Widget _buildStatusLeading(VoiceState voiceState, ThemeData theme) {
    switch (voiceState.inputStatus) {
      case VoiceInputStatus.initializing:
      case VoiceInputStatus.processing:
        return SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: theme.colorScheme.primary,
          ),
        );
      case VoiceInputStatus.listening:
        return Icon(Icons.mic, color: theme.colorScheme.error);
      case VoiceInputStatus.speechDetected:
        return Icon(Icons.graphic_eq, color: theme.colorScheme.error);
      case VoiceInputStatus.speaking:
        return Icon(Icons.volume_up, color: theme.colorScheme.primary);
      case VoiceInputStatus.paused:
        return Icon(
          Icons.pause_circle_outline,
          color: theme.colorScheme.secondary,
        );
      case VoiceInputStatus.recognized:
        return Icon(
          Icons.check_circle_outline,
          color: theme.colorScheme.primary,
        );
      case VoiceInputStatus.timeout:
        return Icon(
          Icons.timer_off_outlined,
          color: theme.colorScheme.tertiary,
        );
      case VoiceInputStatus.permissionDenied:
        return Icon(Icons.mic_off, color: theme.colorScheme.error);
      case VoiceInputStatus.error:
        return Icon(Icons.error_outline, color: theme.colorScheme.error);
      case VoiceInputStatus.idle:
        return Icon(Icons.mic_none, color: theme.colorScheme.primary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final voiceState = ref.watch(voiceProvider);
    final voiceNotifier = ref.read(voiceProvider.notifier);
    final showRetry =
        voiceState.inputStatus == VoiceInputStatus.timeout ||
        voiceState.inputStatus == VoiceInputStatus.error ||
        (voiceState.inputStatus == VoiceInputStatus.permissionDenied &&
            !voiceState.micPermanentlyDenied);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            key: const Key('voice_assistant_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _buildStatusLeading(voiceState, theme),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _statusLabel(voiceState),
                      key: const Key('voice_status_label'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (voiceState.isSpeaking)
                    FilledButton.tonalIcon(
                      key: const Key('sheet_stop_speaking_button'),
                      onPressed: voiceNotifier.stopSpeaking,
                      icon: const Icon(Icons.volume_off, size: 16),
                      label: const Text('Stop speaking'),
                    )
                  else
                    FilterChip(
                      key: const Key('voice_hands_free_chip'),
                      label: const Text('Hands-free'),
                      visualDensity: VisualDensity.compact,
                      selected: voiceState.continuousHandsFree,
                      onSelected: voiceNotifier.setHandsFree,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (voiceState.liveTranscript.isNotEmpty)
                Container(
                  key: const Key('voice_transcript_box'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'You: ${voiceState.liveTranscript}',
                    key: const Key('voice_transcript_text'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              if (voiceState.lastAssistantReply.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  key: const Key('voice_reply_box'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    voiceState.lastAssistantReply,
                    key: const Key('voice_reply_text'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
              if (voiceState.errorMessage != null || showRetry) ...[
                const SizedBox(height: 8),
                if (voiceState.errorMessage != null)
                  Text(
                    voiceState.errorMessage!,
                    key: const Key('voice_error_text'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (showRetry)
                      FilledButton.tonalIcon(
                        key: const Key('voice_retry_button'),
                        onPressed: voiceNotifier.retryListening,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Retry'),
                      ),
                    if (voiceState.micPermanentlyDenied)
                      OutlinedButton.icon(
                        key: const Key('voice_open_settings_button'),
                        onPressed: voiceNotifier.openAppSettings,
                        icon: const Icon(Icons.settings_outlined, size: 16),
                        label: const Text('Open App Settings'),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.icon(
                    key: const Key('voice_ptt_button'),
                    onPressed: voiceNotifier.toggleListening,
                    icon: Icon(voiceState.isMicActive ? Icons.stop : Icons.mic),
                    label: Text(voiceState.isMicActive ? 'Stop' : 'Speak'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('voice_text_input'),
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submitTyped(),
                      decoration: InputDecoration(
                        hintText: 'Or type a command...',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        suffixIcon: IconButton(
                          key: const Key('voice_send_button'),
                          tooltip: 'Send command',
                          icon: const Icon(Icons.send, size: 18),
                          onPressed: _submitTyped,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final prompt in _quickPrompts)
                    ActionChip(
                      label: Text(prompt),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => voiceNotifier.submitUtterance(prompt),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

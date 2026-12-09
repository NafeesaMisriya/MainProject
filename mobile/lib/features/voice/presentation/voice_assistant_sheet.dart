import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:routewise/features/voice/providers/voice_provider.dart';

/// Push-to-talk two-way voice sheet with visible transcript, stop-speaking
/// control, and typed command fallback (Rule 4 — no always-listening).
class VoiceAssistantSheet extends ConsumerStatefulWidget {
  const VoiceAssistantSheet({super.key});

  @override
  ConsumerState<VoiceAssistantSheet> createState() =>
      _VoiceAssistantSheetState();
}

class _VoiceAssistantSheetState extends ConsumerState<VoiceAssistantSheet> {
  final TextEditingController _textController = TextEditingController();

  static const _quickPrompts = <String>[
    'Find cafes',
    'Something closer',
    'Why the first one',
    'Add the first one as a stop',
    'Show more',
    'All nearby',
  ];

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _submitTyped() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    ref.read(voiceProvider.notifier).submitUtterance(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final voiceState = ref.watch(voiceProvider);
    final voiceNotifier = ref.read(voiceProvider.notifier);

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
                  Icon(
                    voiceState.isListening ? Icons.mic : Icons.mic_none,
                    color: voiceState.isListening
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      voiceState.isListening
                          ? 'Listening (push-to-talk)...'
                          : 'RouteWise Voice Assistant',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (voiceState.isSpeaking)
                    FilledButton.tonalIcon(
                      key: const Key('sheet_stop_speaking_button'),
                      onPressed: voiceNotifier.stopSpeaking,
                      icon: const Icon(Icons.volume_off, size: 16),
                      label: const Text('Stop speaking'),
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
              if (voiceState.errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  voiceState.errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
                if (voiceState.micPermanentlyDenied) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const Key('voice_open_settings_button'),
                      onPressed: voiceNotifier.openAppSettings,
                      icon: const Icon(Icons.settings_outlined, size: 16),
                      label: const Text('Open App Settings'),
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.icon(
                    key: const Key('voice_ptt_button'),
                    onPressed: voiceNotifier.toggleListening,
                    icon: Icon(voiceState.isListening ? Icons.stop : Icons.mic),
                    label: Text(voiceState.isListening ? 'Stop mic' : 'Speak'),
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

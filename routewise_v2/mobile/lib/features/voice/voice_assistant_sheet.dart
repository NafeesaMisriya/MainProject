import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import 'voice_provider.dart';

/// Push-to-talk voice assistant bottom sheet with visible transcript,
/// listening/speaking indicators, confirmation controls, and text fallback.
class VoiceAssistantSheet extends ConsumerStatefulWidget {
  const VoiceAssistantSheet({super.key});

  @override
  ConsumerState<VoiceAssistantSheet> createState() =>
      _VoiceAssistantSheetState();
}

class _VoiceAssistantSheetState extends ConsumerState<VoiceAssistantSheet> {
  final TextEditingController _textController = TextEditingController();

  static const List<String> _examplePrompts = [
    'Find restaurants nearby',
    'Show fuel stations',
    'Find vegetarian restaurants',
    'How far is this place?',
    'Add this place as a stop',
  ];

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _submitText() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    await ref.read(voiceProvider.notifier).handleCommand(text);
  }

  @override
  Widget build(BuildContext context) {
    final voice = ref.watch(voiceProvider);
    final ctrl = ref.read(voiceProvider.notifier);
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.assistant_navigation,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'RouteWise Voice Assistant',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: voice.isMuted ? 'Unmute voice' : 'Mute voice',
                  onPressed: ctrl.toggleMute,
                  icon: Icon(
                    voice.isMuted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                  ),
                ),
                if (voice.isSpeaking)
                  TextButton.icon(
                    onPressed: ctrl.stopSpeaking,
                    icon: const Icon(Icons.stop_circle_outlined, size: 18),
                    label: const Text('Stop'),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            _StatusIndicatorRow(voice: voice),
            if (voice.transcript.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'You: "${voice.transcript}"',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (voice.assistantReply.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Card(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.45,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Text(voice.assistantReply),
                ),
              ),
            ],
            if (voice.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                voice.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (voice.pendingAction != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: ctrl.confirmPendingAction,
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Confirm'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: ctrl.cancelPendingAction,
                      child: const Text('Cancel'),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Center(
              child: FilledButton.icon(
                onPressed: voice.isListening
                    ? ctrl.stopListening
                    : ctrl.startPushToTalk,
                icon: Icon(
                  voice.isListening ? Icons.stop_rounded : Icons.mic_rounded,
                ),
                label: Text(
                  voice.isListening ? 'Stop listening' : 'Tap to speak',
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final prompt in _examplePrompts)
                  ActionChip(
                    label: Text(prompt),
                    onPressed: () => ctrl.handleCommand(prompt),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _submitText(),
                    decoration: const InputDecoration(
                      hintText: 'Or type a travel command…',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton.filled(
                  tooltip: 'Send command',
                  onPressed: _submitText,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusIndicatorRow extends StatelessWidget {
  const _StatusIndicatorRow({required this.voice});

  final VoiceState voice;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (voice.status) {
      VoiceStatus.listening => ('Listening…', AppColors.secondary),
      VoiceStatus.speaking => ('Speaking…', AppColors.primary),
      VoiceStatus.awaitingConfirmation => (
        'Waiting for your confirmation',
        AppColors.warning,
      ),
      VoiceStatus.error => ('Voice input issue', AppColors.danger),
      VoiceStatus.idle => ('Ready (push-to-talk)', AppColors.success),
    };
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ],
    );
  }
}

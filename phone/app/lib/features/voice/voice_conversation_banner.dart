import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/dock_theme.dart';
import 'voice_conversation_controller.dart';

class VoiceConversationBanner extends StatelessWidget {
  const VoiceConversationBanner({
    super.key,
    required this.controller,
  });

  final VoiceConversationController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isActive) {
          return const SizedBox.shrink();
        }
        final colors = context.dockColors;
        final type = context.dockTypography;
        final phase = controller.phase;
        final (IconData icon, Color tint) = switch (phase) {
          VoiceConversationPhase.listening => (
            CupertinoIcons.waveform,
            colors.accent,
          ),
          VoiceConversationPhase.countdown => (
            CupertinoIcons.clock,
            colors.accent,
          ),
          VoiceConversationPhase.review => (
            CupertinoIcons.square_pencil,
            colors.accent,
          ),
          VoiceConversationPhase.sending => (
            CupertinoIcons.arrow_up_circle_fill,
            colors.accent,
          ),
          VoiceConversationPhase.waitingForConnection => (
            CupertinoIcons.wifi_slash,
            colors.waiting,
          ),
          VoiceConversationPhase.thinking => (
            CupertinoIcons.arrow_2_circlepath,
            colors.working,
          ),
          VoiceConversationPhase.speaking => (
            CupertinoIcons.speaker_2,
            colors.done,
          ),
          VoiceConversationPhase.idle => (
            CupertinoIcons.mic,
            colors.secondaryLabel,
          ),
        };

        return Container(
          key: const Key('voice_conversation_banner'),
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.secondaryBackground,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.separator, width: 0.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(icon, size: 17, color: tint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      controller.phaseLabel,
                      key: const Key('voice_conversation_phase_label'),
                      style: type.headline.copyWith(fontSize: 15),
                    ),
                  ),
                  if (phase == VoiceConversationPhase.countdown ||
                      phase == VoiceConversationPhase.review) ...[
                    TextButton(
                      key: const Key('voice_conversation_undo_button'),
                      onPressed: controller.undoPendingSend,
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (phase == VoiceConversationPhase.review) ...[
                    FilledButton(
                      key: const Key('voice_conversation_send_button'),
                      onPressed: controller.sendNow,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('Send'),
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (phase == VoiceConversationPhase.waitingForConnection) ...[
                    TextButton(
                      key: const Key('voice_conversation_retry_button'),
                      onPressed: controller.retrySend,
                      child: const Text('Resend'),
                    ),
                    const SizedBox(width: 4),
                  ],
                  OutlinedButton(
                    key: const Key('voice_conversation_end_button'),
                    onPressed: controller.endConversation,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(
                        color: colors.error.withValues(alpha: 0.4),
                      ),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: const Text('Finish'),
                  ),
                ],
              ),
              if (controller.transcript.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  controller.transcript,
                  key: const Key('voice_conversation_transcript'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: type.callout.copyWith(color: colors.label),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

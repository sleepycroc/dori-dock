// allow: SIZE_OK — cohesive message role bubble/card layout and evidence list for owner, requester, dori, lane, and system roles
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';
import 'file_segment_widgets.dart';
import 'message_markdown.dart';

class MessageRowWidget extends StatelessWidget {
  const MessageRowWidget({
    super.key,
    required this.message,
    required this.apiClient,
    required this.onOpenBlob,
    required this.onOpenUrl,
    this.doriName = 'Dori',
    this.requesterName,
    this.showsOwnerMentionBadge = false,
    this.onSpeakReply,
    this.isSpeaking = false,
  });

  final ChatMessage message;
  final BridgeApiClient apiClient;
  final Future<void> Function(BlobMetadata blob) onOpenBlob;
  final Future<void> Function(String url) onOpenUrl;
  final String doriName;
  final String? requesterName;
  final bool showsOwnerMentionBadge;
  final VoidCallback? onSpeakReply;
  final bool isSpeaking;

  static String formatMessageTime(DateTime utcTime) {
    final local = utcTime.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }

  List<Object> _numberSegments() {
    var imageCount = 0;
    var videoCount = 0;
    var fileCount = 0;
    final items = <Object>[];
    for (final seg in message.segments) {
      switch (seg) {
        case TextChatSegment():
          if (seg.text.isNotEmpty) items.add(seg);
        case FileChatSegment():
          final kind = seg.kind;
          final idx = switch (kind) {
            ChatAttachmentKind.image => ++imageCount,
            ChatAttachmentKind.video => ++videoCount,
            ChatAttachmentKind.file => ++fileCount,
          };
          items.add(
            NumberedFileSegment(
              blob: seg.blob,
              kind: kind,
              token: kind.tokenForIndex(idx),
            ),
          );
        case MissingFileChatSegment():
          items.add(seg);
      }
    }
    return items;
  }

  /// Whether the message is a Slack question: the requester role, or a Slack
  /// message from neither the owner nor Dori.
  bool get showsAsRequester =>
      message.role == ChatMessageRole.requester ||
      message.isRequester ||
      (message.source == 'slack' && message.role == ChatMessageRole.system);

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    if (showsAsRequester) return _buildRequesterBubble(colors, type);
    return switch (message.role) {
      ChatMessageRole.owner => _buildOwnerBubble(colors, type),
      ChatMessageRole.requester => _buildRequesterBubble(colors, type),
      ChatMessageRole.dori => _buildDoriBubble(colors, type),
      ChatMessageRole.lane => _buildLaneCard(colors, type),
      ChatMessageRole.system => _buildSystemNote(colors, type),
    };
  }

  Widget _buildOwnerBubble(DockColors colors, DockTypography type) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: Column(
          key: Key('message_owner_${message.id}'),
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.accent,
                borderRadius: BorderRadius.circular(
                  DockMetrics.ownerBubbleRadius,
                ),
              ),
              child: Padding(
                padding: DockMetrics.bubbleInset,
                child: _buildSegmentsColumn(
                  colors: colors,
                  type: type,
                  textStyle: type.body,
                  textColor: colors.onAccent,
                  linkColor: colors.onAccent,
                  chipBackground: colors.onAccent.withValues(alpha: 0.16),
                  chipForeground: colors.onAccent,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message.source == 'voice') ...[
                  Semantics(
                    label: 'Dictated',
                    child: Icon(
                      CupertinoIcons.mic_fill,
                      size: 11,
                      color: colors.tertiaryLabel,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  'Me · ${formatMessageTime(message.createdAt)}',
                  style: type.caption2.copyWith(color: colors.tertiaryLabel),
                ),
              ],
            ),
            if (message.evidence.isNotEmpty) ...[
              const SizedBox(height: 6),
              _buildEvidenceColumn(colors, type),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRequesterBubble(DockColors colors, DockTypography type) {
    final resolvedName =
        (requesterName != null && requesterName!.trim().isNotEmpty)
        ? requesterName!.trim()
        : 'Slack requester';

    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        key: Key('message_requester_${message.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SlackRequesterAvatar(
            name: resolvedName,
            size: DockMetrics.avatarSizeMessage,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 296),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        resolvedName,
                        style: type.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.slack,
                        ),
                      ),
                      DockCapsuleBadge(label: 'Slack', tint: colors.slack),
                      if (showsOwnerMentionBadge)
                        DockCapsuleBadge(
                          label: 'Owner mention',
                          tint: colors.ownerMention,
                        ),
                      Text(
                        formatMessageTime(message.createdAt),
                        style: type.caption2.copyWith(
                          color: colors.tertiaryLabel,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.slack.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(
                        DockMetrics.slackRequesterBubbleRadius,
                      ),
                      border: Border.all(
                        color: colors.slack.withValues(alpha: 0.24),
                      ),
                    ),
                    child: Padding(
                      padding: DockMetrics.bubbleInset,
                      child: _buildSegmentsColumn(
                        colors: colors,
                        type: type,
                        textStyle: type.body,
                        textColor: colors.label,
                        chipBackground: colors.slack.withValues(alpha: 0.12),
                        chipForeground: colors.slack,
                      ),
                    ),
                  ),
                  if (message.evidence.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _buildEvidenceColumn(colors, type),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDoriBubble(DockColors colors, DockTypography type) {
    final resolvedDori = doriName.trim().isEmpty ? 'Dori' : doriName.trim();
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        key: Key('message_dori_${message.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DoriAvatar(
            name: resolvedDori,
            size: DockMetrics.avatarSizeMessage,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 296),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          resolvedDori,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.label,
                          ),
                        ),
                      ),
                      if (message.source == 'slack') ...[
                        const SizedBox(width: 6),
                        DockCapsuleBadge(
                          label: 'Sent to Slack',
                          tint: colors.slack,
                        ),
                      ],
                      const SizedBox(width: 6),
                      Text(
                        formatMessageTime(message.createdAt),
                        style: type.caption2.copyWith(
                          color: colors.tertiaryLabel,
                        ),
                      ),
                      if (onSpeakReply != null &&
                          message.plainText.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Semantics(
                          button: true,
                          label: isSpeaking
                              ? 'Stop reading'
                              : 'Read reply aloud',
                          child: InkWell(
                            key: Key('message_speak_${message.id}'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: onSpeakReply,
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                isSpeaking
                                    ? CupertinoIcons.stop_fill
                                    : CupertinoIcons.speaker_2,
                                size: 14,
                                color: isSpeaking
                                    ? colors.accent
                                    : colors.secondaryLabel,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.secondaryBackground,
                      borderRadius: BorderRadius.circular(
                        DockMetrics.doriBubbleRadius,
                      ),
                    ),
                    child: Padding(
                      padding: DockMetrics.bubbleInset,
                      child: _buildSegmentsColumn(
                        colors: colors,
                        type: type,
                        textStyle: type.body,
                        textColor: colors.label,
                        linkColor: colors.accent,
                        chipBackground: colors.tertiaryFill,
                        chipForeground: colors.accent,
                      ),
                    ),
                  ),
                  if (message.evidence.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _buildEvidenceColumn(colors, type),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLaneCard(DockColors colors, DockTypography type) {
    final laneKey = message.laneKey?.trim();
    return Container(
      key: Key('message_lane_${message.id}'),
      width: double.infinity,
      padding: DockMetrics.laneCardPadding,
      decoration: BoxDecoration(
        color: colors.secondaryBackground,
        borderRadius: BorderRadius.circular(DockMetrics.laneCardRadius),
        border: Border.all(color: colors.separator),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.hammer_fill,
                size: 13,
                color: colors.secondaryLabel,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Row(
                  children: [
                    Text(
                      'Lane report',
                      style: type.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.label,
                      ),
                    ),
                    if (laneKey != null && laneKey.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Container(
                          padding: DockMetrics.badgePadding,
                          decoration: BoxDecoration(
                            color: colors.tertiaryFill,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            laneKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type.caption2.copyWith(
                              color: colors.secondaryLabel,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Text(
                formatMessageTime(message.createdAt),
                style: type.caption2.copyWith(color: colors.tertiaryLabel),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _buildSegmentsColumn(
            colors: colors,
            type: type,
            textStyle: type.callout,
            textColor: colors.label,
            linkColor: colors.accent,
            chipBackground: colors.tertiaryFill,
            chipForeground: colors.accent,
          ),
          if (message.evidence.isNotEmpty) ...[
            const SizedBox(height: 6),
            _buildEvidenceColumn(colors, type),
          ],
        ],
      ),
    );
  }

  Widget _buildSystemNote(DockColors colors, DockTypography type) {
    final text = message.plainText;
    return Padding(
      key: Key('message_system_${message.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
      child: Center(
        child: Text(
          text.isEmpty ? 'System notice' : 'System · $text',
          textAlign: TextAlign.center,
          style: type.caption.copyWith(color: colors.secondaryLabel),
        ),
      ),
    );
  }

  Widget _buildSegmentsColumn({
    required DockColors colors,
    required DockTypography type,
    required TextStyle textStyle,
    required Color textColor,
    required Color chipBackground,
    required Color chipForeground,
    Color? linkColor,
  }) {
    final items = _numberSegments();
    if (items.isEmpty) return const SizedBox.shrink();

    final children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) children.add(const SizedBox(height: 6));
      final item = items[i];
      if (item is TextChatSegment) {
        // Without a link color the text shows as written, as the Mac shows
        // untrusted requester text so that it cannot disguise a link.
        children.add(
          linkColor == null
              ? SelectableText(
                  item.text.trim(),
                  style: textStyle.copyWith(color: textColor),
                )
              : MarkdownMessageText(
                  text: item.text.trim(),
                  style: textStyle.copyWith(color: textColor),
                  linkColor: linkColor,
                  onOpenUrl: onOpenUrl,
                  // Slack text links only to the web, as on the Mac.
                  webLinksOnly: message.source == 'slack',
                ),
        );
      } else if (item is NumberedFileSegment) {
        children.add(
          FileSegmentView(
            numbered: item,
            apiClient: apiClient,
            chipBackground: chipBackground,
            chipForeground: chipForeground,
            onTap: () => onOpenBlob(item.blob),
          ),
        );
      } else if (item is MissingFileChatSegment) {
        children.add(
          Container(
            key: Key('missing_file_${message.id}_${children.length}'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: colors.error.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(DockMetrics.tokenRadius),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  CupertinoIcons.exclamationmark_triangle,
                  size: 14,
                  color: colors.error,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Missing file (${item.name})',
                    style: type.caption.copyWith(
                      color: colors.error,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _buildEvidenceColumn(DockColors colors, DockTypography type) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < message.evidence.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          switch (message.evidence[i]) {
            final UrlChatEvidence ev => InkWell(
              key: Key('evidence_url_${message.id}_$i'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => onOpenUrl(ev.url),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.link, size: 13, color: colors.accent),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        ev.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.caption.copyWith(
                          color: colors.accent,
                          decoration: TextDecoration.underline,
                          decorationColor: colors.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            final FileChatEvidence ev => InkWell(
              key: Key('evidence_file_${message.id}_$i'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => onOpenBlob(ev.blob),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.doc, size: 13, color: colors.accent),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        ev.blob.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.caption.copyWith(
                          color: colors.accent,
                          decoration: TextDecoration.underline,
                          decorationColor: colors.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            final TextChatEvidence ev => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    CupertinoIcons.doc_text,
                    size: 13,
                    color: colors.secondaryLabel,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: SelectableText(
                      ev.text,
                      style: type.caption.copyWith(
                        color: colors.secondaryLabel,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          },
        ],
      ],
    );
  }
}

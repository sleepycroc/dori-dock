import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/chat_models.dart';
import '../../core/theme/dock_theme.dart';

/// Capsule status badge matching macOS `StatusBadge` in `DockStyle.swift`.
class ThreadStatusChip extends StatelessWidget {
  const ThreadStatusChip({
    super.key,
    required this.status,
    this.customStatusName,
  });

  final ChatThreadStatus status;
  final String? customStatusName;

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final hasCustom =
        customStatusName != null && customStatusName!.trim().isNotEmpty;
    final tint = colors.statusTint(status, isCustom: hasCustom);
    final label = hasCustom ? customStatusName!.trim() : status.label;
    final icon = dockStatusIcon(status, isCustom: hasCustom);

    return Container(
      padding: DockMetrics.statusBadgePadding,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(DockMetrics.badgeRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: tint),
          const SizedBox(width: 4),
          Text(
            label,
            style: type.caption.copyWith(
              color: tint,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// The profile's sidebar views as one scrolling row of capsules, matching
/// macOS `SidebarViewRow` in `MainWindowView.swift`: the name beside a count
/// capsule, tinted with the accent when selected.
class ThreadViewSwitcher extends StatelessWidget {
  const ThreadViewSwitcher({
    super.key,
    required this.views,
    required this.selectedViewId,
    required this.onSelected,
  });

  final List<ChatView> views;
  final String? selectedViewId;
  final ValueChanged<String> onSelected;

  /// The threads in [view], counted once per group like the Mac.
  static int countOf(ChatView view) =>
      view.groups.fold(0, (sum, group) => sum + group.threadIds.length);

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    return SizedBox(
      height: DockMetrics.minTouchTarget,
      child: ListView.separated(
        key: const Key('threads_view_switcher'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: views.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final view = views[index];
          final selected = view.id == selectedViewId;
          final foreground = selected ? colors.accent : colors.label;
          return Semantics(
            selected: selected,
            button: true,
            child: InkWell(
              key: Key('threads_view_${view.id}'),
              borderRadius: BorderRadius.circular(DockMetrics.badgeRadius),
              onTap: () => onSelected(view.id),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.accent.withValues(alpha: 0.12)
                        : colors.secondaryGroupedBackground,
                    borderRadius: BorderRadius.circular(
                      DockMetrics.badgeRadius,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        view.name,
                        maxLines: 1,
                        style: type.subheadline.copyWith(
                          color: foreground,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? colors.accent.withValues(alpha: 0.16)
                              : colors.secondaryLabel.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(
                            DockMetrics.badgeRadius,
                          ),
                        ),
                        child: Text(
                          '${countOf(view)}',
                          key: Key('threads_view_count_${view.id}'),
                          style: type.caption.copyWith(
                            color: selected
                                ? colors.accent
                                : colors.secondaryLabel,
                            fontWeight: FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Row details of a thread, as macOS `ThreadRow` derives them.
extension ThreadRowDetails on ChatThread {
  /// Whether the thread came from Slack.
  bool get isSlack => slackSenderName != null || slackChannelName != null;

  /// "sender · channel", as macOS `ThreadRow.slackSubtitle`.
  String? get slackSubtitle {
    final parts = [
      for (final part in [slackSenderName, slackChannelName])
        if (part != null && part.trim().isNotEmpty) part.trim(),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// The resolved custom status name, or null for the built-in status.
  String? get customStatusName {
    final label = customStatusLabel?.trim();
    return label == null || label.isEmpty ? null : label;
  }
}

/// Indigo capsule with the open to-do count, matching macOS `SlackTodoCountBadge`.
class SlackTodoCountBadge extends StatelessWidget {
  const SlackTodoCountBadge({super.key, required this.count});

  final int count;

  static String? text(int count) =>
      count > 0 ? '$count ${count == 1 ? 'to-do' : 'to-dos'}' : null;

  @override
  Widget build(BuildContext context) {
    final label = text(count);
    if (label == null) return const SizedBox.shrink();
    return Semantics(
      label: '$count open ${count == 1 ? 'to-do' : 'to-dos'}',
      excludeSemantics: true,
      child: DockCapsuleBadge(label: label, tint: context.dockColors.slack),
    );
  }
}

/// Indigo capsule matching macOS `SlackLinkedMarker`.
class SlackLinkedMarker extends StatelessWidget {
  const SlackLinkedMarker({super.key});

  @override
  Widget build(BuildContext context) {
    return DockCapsuleBadge(
      label: 'Slack linked',
      icon: CupertinoIcons.link,
      tint: context.dockColors.slack,
    );
  }
}

/// A thread's labels as small neutral chips.
class ThreadLabelChips extends StatelessWidget {
  const ThreadLabelChips({super.key, required this.labels});

  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final label in labels)
          Container(
            padding: DockMetrics.badgePadding,
            decoration: BoxDecoration(
              color: colors.tertiaryFill,
              borderRadius: BorderRadius.circular(DockMetrics.badgeRadius),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type.caption2.copyWith(
                color: colors.secondaryLabel,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

/// Thread list row matching macOS `ThreadRow` in `DockStyle.swift`:
/// 8pt status dot, one-line title (semibold when unseenDone) with the Slack and
/// owner-mention badges, the Slack sender and channel, caption metadata
/// (`Status · relative time`, Slack linked), label chips, the open to-do count,
/// and a 7pt accent unseen dot.
class ThreadRowTile extends StatelessWidget {
  const ThreadRowTile({
    super.key,
    required this.thread,
    required this.onTap,
    this.now,
    this.customStatusName,
    this.showsSlackBadge = false,
    this.ownerMentionText,
  });

  final ChatThread thread;
  final VoidCallback onTap;
  final DateTime? now;

  /// Overrides the thread's own custom status name.
  final String? customStatusName;

  /// Shows the Slack badge even for a thread without Slack details.
  final bool showsSlackBadge;

  /// Overrides the thread's own owner-mention marker.
  final String? ownerMentionText;

  static String formatTimestamp(DateTime utcTime, {DateTime? now}) {
    final ref = (now ?? DateTime.now()).toUtc();
    final diff = ref.difference(utcTime.toUtc());
    if (diff.isNegative || diff.inSeconds < 45) {
      return 'just now';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return '${diff.inHours}h ago';
    }
    if (diff.inDays == 1) {
      return 'yesterday';
    }
    if (diff.inDays < 7) {
      return '${diff.inDays}d ago';
    }
    final local = utcTime.toLocal();
    final sameYear = local.year == ref.toLocal().year;
    if (sameYear) {
      return '${local.month}.${local.day}';
    }
    return '${local.year}.${local.month}.${local.day}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final override = customStatusName?.trim();
    final customName = override != null && override.isNotEmpty
        ? override
        : thread.customStatusName;
    final statusTint = customName == null
        ? colors.statusTint(thread.status)
        : override != null && override.isNotEmpty
        ? colors.customStatus
        : colors.customStatusTint(thread.customStatusColor);
    final statusText = customName ?? thread.status.label;
    final laneBadge = thread.laneKey?.trim();
    final mentionText =
        ownerMentionText ?? (thread.slackOwnerMention ? '@you' : null);
    final slackSubtitle = thread.slackSubtitle;
    final captionStyle = type.caption.copyWith(color: colors.secondaryLabel);

    return Material(
      key: Key('thread_tile_${thread.id}'),
      color: colors.secondaryGroupedBackground,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: DockMetrics.minTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ExcludeSemantics(
                  child: Container(
                    key: Key('thread_status_dot_${thread.id}'),
                    width: DockMetrics.statusDotSize,
                    height: DockMetrics.statusDotSize,
                    decoration: BoxDecoration(
                      color: statusTint,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              thread.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type.body.copyWith(
                                fontWeight: thread.unseenDone
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: colors.label,
                              ),
                            ),
                          ),
                          if (showsSlackBadge || thread.isSlack) ...[
                            const SizedBox(width: 6),
                            DockCapsuleBadge(
                              key: Key('thread_slack_badge_${thread.id}'),
                              label: 'Slack',
                              tint: colors.slack,
                            ),
                          ],
                          if (mentionText != null) ...[
                            const SizedBox(width: 6),
                            Semantics(
                              label: 'Owner mention',
                              child: DockCapsuleBadge(
                                key: Key('thread_owner_mention_${thread.id}'),
                                label: mentionText,
                                tint: colors.ownerMention,
                              ),
                            ),
                          ],
                          if (laneBadge != null && laneBadge.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: DockMetrics.badgePadding,
                              decoration: BoxDecoration(
                                color: colors.tertiaryFill,
                                borderRadius: BorderRadius.circular(
                                  DockMetrics.badgeRadius,
                                ),
                              ),
                              child: Text(
                                laneBadge,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type.caption2.copyWith(
                                  color: colors.secondaryLabel,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (slackSubtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          slackSubtitle,
                          key: Key('thread_slack_subtitle_${thread.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: captionStyle,
                        ),
                      ],
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Text(
                            statusText,
                            key: Key('thread_status_text_${thread.id}'),
                            style: captionStyle,
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text('·', style: captionStyle),
                          ),
                          Flexible(
                            child: Text(
                              formatTimestamp(thread.updatedAt, now: now),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: captionStyle,
                            ),
                          ),
                          if (thread.slackLinked) ...[
                            const SizedBox(width: 4),
                            SlackLinkedMarker(
                              key: Key('thread_slack_linked_${thread.id}'),
                            ),
                          ],
                        ],
                      ),
                      if (thread.labels.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        ThreadLabelChips(
                          key: Key('thread_labels_${thread.id}'),
                          labels: thread.labels,
                        ),
                      ],
                    ],
                  ),
                ),
                if (thread.openTodoCount > 0) ...[
                  const SizedBox(width: 8),
                  SlackTodoCountBadge(
                    key: Key('thread_todo_badge_${thread.id}'),
                    count: thread.openTodoCount,
                  ),
                ],
                if (thread.unseenDone) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    label: 'Task complete',
                    child: Container(
                      key: Key('thread_unseen_dot_${thread.id}'),
                      width: DockMetrics.unseenDotSize,
                      height: DockMetrics.unseenDotSize,
                      decoration: BoxDecoration(
                        color: colors.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 14,
                  color: colors.tertiaryLabel,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

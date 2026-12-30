// allow: SIZE_OK — cohesive ThreadScreen owning live message updates, markSeen, attachment opening, and bottom composer
import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/events.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';
import '../composer/composer.dart';
import '../threads/thread_widgets.dart';
import 'attachment_opener.dart';
import 'message_widgets.dart';

class ThreadScreen extends StatefulWidget {
  const ThreadScreen({
    super.key,
    required this.apiClient,
    required this.profile,
    this.profileName,
    this.onProfileNameResolved,
    this.threadId,
    this.initialTitle,
    this.attachmentOpener = const PlatformAttachmentOpener(),
    this.composerBuilder,
    this.onSpeakMessage,
    this.speakingMessageId,
    this.headerActions,
    this.onMessagesChanged,
  });

  final BridgeApiClient apiClient;
  final String profile;
  final String? profileName;
  final void Function(String name)? onProfileNameResolved;
  final String? threadId;
  final String? initialTitle;
  final AttachmentOpener attachmentOpener;
  final Widget Function({
    required String profile,
    String? thread,
    required void Function(String threadId) onSent,
  })? composerBuilder;
  final void Function(ChatMessage message)? onSpeakMessage;
  final String? speakingMessageId;
  final List<Widget>? headerActions;
  final void Function(List<ChatMessage> messages)? onMessagesChanged;

  @override
  State<ThreadScreen> createState() => ThreadScreenState();
}

class ThreadScreenState extends State<ThreadScreen> {
  static const double _autoLoadExtent = 300;

  final ScrollController _scrollController = ScrollController();
  final Key _latestPageKey = UniqueKey();
  StreamSubscription<BridgeEvent>? _eventsSub;

  String? _activeThreadId;
  ChatThread? _thread;
  List<ChatMessage> _messages = const <ChatMessage>[];

  /// How many of [_messages] came from older pages. They grow upward from the
  /// first message after them, so loading them does not move what is on screen.
  int _olderCount = 0;
  String? _olderCursor;
  bool _loadingOlder = false;
  String? _olderError;
  bool _scrollAfterLoad = true;
  bool _loading = false;
  String? _errorMessage;
  int _revision = 0;

  /// The profile's name when none was passed in, once the Mac lists it.
  String? _lookedUpProfileName;

  String? get _profileName => widget.profileName ?? _lookedUpProfileName;

  /// The thread this screen shows, including one created after it opened.
  String? get activeThreadId => _activeThreadId;

  @override
  void initState() {
    super.initState();
    _activeThreadId = widget.threadId;
    _eventsSub = widget.apiClient.events.listen(_handleEvent);
    if (_activeThreadId != null) {
      unawaited(_loadThread(markSeen: true));
    }
    if (widget.profileName == null) {
      unawaited(_lookUpProfileName());
    }
  }

  /// Until the name arrives, or when the Mac cannot be asked or does not know
  /// the profile, the thread shows the default name.
  Future<void> _lookUpProfileName() async {
    final profileId = widget.profile;
    final Map<String, dynamic> res;
    try {
      res = await widget.apiClient.callChat(
        'profiles.list',
        const <String, dynamic>{},
      );
    } on BridgeApiException {
      return;
    } on BridgeNetworkException {
      return;
    }
    if (!mounted || widget.profile != profileId || widget.profileName != null) {
      return;
    }
    final rawProfiles = res['profiles'] as List<dynamic>? ?? const <dynamic>[];
    for (final item in rawProfiles) {
      final profile = ChatProfile.fromJson(
        Map<String, dynamic>.from(item as Map),
      );
      if (profile.id == profileId) {
        final onResolved = widget.onProfileNameResolved;
        if (onResolved != null) {
          onResolved(profile.name);
        } else {
          setState(() => _lookedUpProfileName = profile.name);
        }
        return;
      }
    }
  }

  @override
  void dispose() {
    unawaited(_eventsSub?.cancel());
    _scrollController.dispose();
    super.dispose();
  }

  void _handleEvent(BridgeEvent event) {
    final threadId = _activeThreadId;
    if (threadId == null) return;
    if (event.type == 'resync') {
      unawaited(_loadThread(silent: true, markSeen: true));
      return;
    }
    if ((event.type == 'thread.changed' || event.type == 'thread.done') &&
        (event.profile == null || event.profile == widget.profile)) {
      final rawThread = event.payload['thread'];
      if (rawThread is Map && rawThread['id'] != null) {
        if (rawThread['id'] != threadId) return;
      }
      unawaited(
        _loadThread(
          silent: true,
          markSeen: event.type == 'thread.done',
        ),
      );
    }
  }

  Future<void> _loadThread({
    bool silent = false,
    bool markSeen = false,
  }) async {
    final threadId = _activeThreadId;
    if (threadId == null) return;
    final rev = ++_revision;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final res = await widget.apiClient.callChat(
        'threads.get',
        <String, dynamic>{
          'profile': widget.profile,
          'thread': threadId,
        },
      );
      if (!mounted || rev != _revision) return;
      final detail = ChatThreadDetail.fromJson(res);
      final previousCount = _messages.length;
      final following = _olderCount == 0 || _isNearBottom;
      setState(() {
        _thread = detail.thread;
        _showLatestPage(detail);
        _loading = false;
        _errorMessage = null;
      });
      widget.onMessagesChanged?.call(detail.messages);
      if (_scrollAfterLoad ||
          following && _messages.length != previousCount) {
        _scrollAfterLoad = false;
        _scrollToBottomSoon();
      }
      if (markSeen) {
        unawaited(_markSeen(threadId));
      }
    } on BridgeApiException catch (e) {
      if (!mounted || rev != _revision) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on BridgeNetworkException catch (e) {
      if (!mounted || rev != _revision) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on Object {
      if (!mounted || rev != _revision) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Could not load the conversation.';
      });
    }
  }

  /// Replaces the messages that the latest page covers and keeps older ones.
  void _showLatestPage(ChatThreadDetail latest) {
    final covered = latest.messages.isEmpty
        ? -1
        : _messages.indexWhere((m) => m.id == latest.messages.first.id);
    if (covered > 0) {
      _messages = <ChatMessage>[
        ..._messages.take(covered),
        ...latest.messages,
      ];
      _olderCount = min(_olderCount, covered);
      return;
    }
    // Nothing older is loaded, or a gap separates it from this page.
    _messages = latest.messages;
    _olderCount = 0;
    _olderCursor = latest.olderCursor;
    _olderError = null;
  }

  Future<void> _loadOlder() async {
    final threadId = _activeThreadId;
    final cursor = _olderCursor;
    if (threadId == null || cursor == null || _loadingOlder) return;
    setState(() {
      _loadingOlder = true;
      _olderError = null;
    });
    ChatThreadDetail? page;
    String? error;
    try {
      page = ChatThreadDetail.fromJson(
        await widget.apiClient.callChat(
          'threads.get',
          <String, dynamic>{
            'profile': widget.profile,
            'thread': threadId,
            'before': cursor,
          },
        ),
      );
    } on BridgeApiException catch (e) {
      error = e.message;
    } on BridgeNetworkException catch (e) {
      error = e.message;
    } on Object {
      error = 'Could not load earlier messages.';
    }
    if (!mounted) return;
    setState(() {
      _loadingOlder = false;
      // A refresh can have replaced the messages this page belongs before.
      if (cursor != _olderCursor) return;
      _olderError = error;
      if (page == null) return;
      _messages = <ChatMessage>[...page.messages, ..._messages];
      _olderCount += page.messages.length;
      _olderCursor = page.olderCursor;
    });
  }

  bool _handleScroll(ScrollUpdateNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.extentBefore < _autoLoadExtent &&
        _olderError == null) {
      unawaited(_loadOlder());
    }
    return false;
  }

  bool get _isNearBottom =>
      _scrollController.hasClients &&
      _scrollController.position.extentAfter < _autoLoadExtent;

  Future<void> _markSeen(String threadId) async {
    try {
      await widget.apiClient.callChat(
        'threads.markSeen',
        <String, dynamic>{
          'profile': widget.profile,
          'thread': threadId,
        },
      );
    } on Object {
      // Non-fatal: thread messages remain visible even if markSeen fails transiently.
    }
  }

  void _scrollToBottomSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.pixels >= position.maxScrollExtent) return;
      _scrollController.jumpTo(position.maxScrollExtent);
      // The extent is an estimate until the last message is laid out.
      _scrollToBottomSoon();
    });
  }

  Future<void> _handleOpenBlob(BlobMetadata blob) async {
    try {
      final file = await widget.apiClient.downloadBlobToCache(blob);
      await widget.attachmentOpener.openFile(file, mimeType: blob.mime);
    } on BridgeApiException catch (e) {
      _showSnack(e.message);
    } on BridgeNetworkException catch (e) {
      _showSnack(e.message);
    } on Object {
      _showSnack('Could not open the file.');
    }
  }

  Future<void> _handleOpenUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) {
      _showSnack('Invalid link.');
      return;
    }
    try {
      final ok = await widget.attachmentOpener.openUrl(uri);
      if (!ok) {
        _showSnack('Could not open the link.');
      }
    } on Object {
      _showSnack('Could not open the link.');
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void reloadThreadForSent(String threadId) {
    _handleSent(threadId);
  }

  void _handleSent(String threadId) {
    final wasNew = _activeThreadId == null;
    if (_activeThreadId != threadId) {
      setState(() {
        _activeThreadId = threadId;
      });
    }
    _scrollAfterLoad = true;
    unawaited(_loadThread(silent: !wasNew, markSeen: true));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final titleText =
        _thread?.displayTitle ??
        widget.initialTitle ??
        (_activeThreadId == null ? 'New conversation' : 'Conversation');
    final composerBuilder = widget.composerBuilder;
    final profileName = _profileName?.trim();
    final thread = _thread;
    final status = thread?.status;
    final customStatusName = thread?.customStatusName;
    final hasSubtitle =
        (profileName != null && profileName.isNotEmpty) || status != null;
    final hasBadges = thread != null && _hasHeaderBadges(thread);
    final textScaler = MediaQuery.textScalerOf(context);
    // Room for a title that wraps to its second line above the subtitle.
    final headerHeight = max(
      kToolbarHeight,
      _lineHeight(textScaler, type.headline) * 2 +
          (hasSubtitle ? 2 + _lineHeight(textScaler, type.caption) : 0) +
          (hasBadges
              ? 4 +
                    max(
                      _lineHeight(textScaler, type.caption),
                      _lineHeight(textScaler, type.caption2) +
                          DockMetrics.badgePadding.vertical,
                    )
              : 0) +
          12,
    );

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.background,
        toolbarHeight: headerHeight,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Divider(height: 0.5, thickness: 0.5, color: colors.separator),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              titleText,
              key: const Key('thread_header_title'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: type.headline,
            ),
            if (hasSubtitle) ...[
              const SizedBox(height: 2),
              Row(
                children: [
                  if (profileName != null && profileName.isNotEmpty)
                    Flexible(
                      child: Text(
                        profileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.caption.copyWith(
                          color: colors.secondaryLabel,
                        ),
                      ),
                    ),
                  if (profileName != null &&
                      profileName.isNotEmpty &&
                      status != null)
                    const SizedBox(width: 10),
                  if (status != null) ...[
                    ExcludeSemantics(
                      child: Container(
                        key: const Key('thread_header_status_dot'),
                        width: DockMetrics.statusDotSize,
                        height: DockMetrics.statusDotSize,
                        decoration: BoxDecoration(
                          color: customStatusName == null
                              ? colors.statusTint(status)
                              : colors.customStatusTint(
                                  thread?.customStatusColor,
                                ),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      customStatusName ?? status.label,
                      key: const Key('thread_header_status_text'),
                      maxLines: 1,
                      style: type.caption.copyWith(
                        color: colors.secondaryLabel,
                      ),
                    ),
                  ],
                ],
              ),
            ],
            if (hasBadges) ...[
              const SizedBox(height: 4),
              _buildHeaderBadges(thread, colors, type),
            ],
          ],
        ),
        actions: [
          if (widget.headerActions != null) ...widget.headerActions!,
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: _buildMessagesArea(colors, type)),
            if (composerBuilder != null)
              composerBuilder(
                profile: widget.profile,
                thread: _activeThreadId,
                onSent: _handleSent,
              )
            else
              Composer(
                profile: widget.profile,
                thread: _activeThreadId,
                onSent: _handleSent,
                apiClient: widget.apiClient,
              ),
          ],
        ),
      ),
    );
  }

  static bool _hasHeaderBadges(ChatThread thread) =>
      thread.isSlack ||
      thread.slackOwnerMention ||
      thread.slackLinked ||
      thread.openTodoCount > 0 ||
      thread.labels.isNotEmpty;

  /// The thread's Slack, to-do and label details on one line, as its row in
  /// the list shows them. It scrolls sideways when they do not fit.
  Widget _buildHeaderBadges(
    ChatThread thread,
    DockColors colors,
    DockTypography type,
  ) {
    final subtitle = thread.slackSubtitle;
    final items = <Widget>[
      if (thread.isSlack) DockCapsuleBadge(label: 'Slack', tint: colors.slack),
      if (thread.slackOwnerMention)
        Semantics(
          label: 'Owner mention',
          child: DockCapsuleBadge(label: '@you', tint: colors.ownerMention),
        ),
      if (subtitle != null)
        Text(
          subtitle,
          maxLines: 1,
          style: type.caption.copyWith(color: colors.secondaryLabel),
        ),
      if (thread.openTodoCount > 0)
        SlackTodoCountBadge(count: thread.openTodoCount),
      if (thread.slackLinked) const SlackLinkedMarker(),
      if (thread.labels.isNotEmpty) ThreadLabelChips(labels: thread.labels),
    ];
    return SingleChildScrollView(
      key: const Key('thread_header_badges'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            items[i],
          ],
        ],
      ),
    );
  }

  static double _lineHeight(TextScaler scaler, TextStyle style) =>
      scaler.scale(style.fontSize!) * (style.height ?? 1);

  Widget _buildMessagesArea(DockColors colors, DockTypography type) {
    if (_activeThreadId == null) {
      final doriLabel = _profileName ?? 'Dori';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DoriAvatar(
                name: doriLabel,
                size: DockMetrics.avatarSizeEmptyState,
              ),
              const SizedBox(height: 10),
              Text(
                'Ask $doriLabel anything',
                style: type.title3,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Start a conversation below with text, voice or files.',
                style: type.callout.copyWith(color: colors.secondaryLabel),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (_loading && _messages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && _messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: type.callout.copyWith(color: colors.secondaryLabel),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => _loadThread(markSeen: true),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (_messages.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _loadThread(markSeen: true),
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Center(
              child: Text(
                'No messages yet.',
                style: type.callout.copyWith(color: colors.secondaryLabel),
              ),
            ),
          ],
        ),
      );
    }

    final mentionId = _ownerMentionMessageId;
    return RefreshIndicator(
      onRefresh: () => _loadThread(markSeen: true),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: _handleScroll,
        child: CustomScrollView(
          controller: _scrollController,
          center: _latestPageKey,
          slivers: [
            if (_olderCursor != null)
              SliverToBoxAdapter(child: _buildOlderHeader(colors, type)),
            // Slivers before the center lay out upward, nearest message first.
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              sliver: SliverList.builder(
                itemCount: _olderCount,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _buildMessage(_messages[_olderCount - 1 - index], mentionId),
                ),
              ),
            ),
            SliverPadding(
              key: _latestPageKey,
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
              sliver: SliverList.separated(
                itemCount: _messages.length - _olderCount,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) =>
                    _buildMessage(_messages[_olderCount + index], mentionId),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The Slack question that routed the thread to the owner: the thread only
  /// says whether the owner was mentioned, so the latest question carries it.
  String? get _ownerMentionMessageId {
    if (_thread?.slackOwnerMention != true) return null;
    for (final message in _messages.reversed) {
      if (message.role == ChatMessageRole.requester || message.isRequester) {
        return message.id;
      }
    }
    return null;
  }

  Widget _buildMessage(ChatMessage message, String? ownerMentionId) {
    final speakCallback = widget.onSpeakMessage;
    return MessageRowWidget(
      message: message,
      apiClient: widget.apiClient,
      onOpenBlob: _handleOpenBlob,
      onOpenUrl: _handleOpenUrl,
      doriName: _profileName ?? 'Dori',
      requesterName: _thread?.slackSenderName,
      showsOwnerMentionBadge: message.id == ownerMentionId,
      onSpeakReply: speakCallback != null ? () => speakCallback(message) : null,
      isSpeaking: widget.speakingMessageId == message.id,
    );
  }

  Widget _buildOlderHeader(DockColors colors, DockTypography type) {
    final error = _olderError;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null) ...[
              Text(
                error,
                textAlign: TextAlign.center,
                style: type.caption.copyWith(color: colors.error),
              ),
              const SizedBox(height: 4),
            ],
            Container(
              decoration: BoxDecoration(
                color: colors.secondaryBackground,
                borderRadius: BorderRadius.circular(DockMetrics.badgeRadius),
                border: Border.all(color: colors.separator, width: 0.5),
              ),
              child: TextButton(
                key: const Key('thread_load_older_button'),
                onPressed: _loadingOlder ? null : _loadOlder,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  minimumSize: const Size(44, 34),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  textStyle: type.caption.copyWith(fontWeight: FontWeight.w500),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_loadingOlder) ...[
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: colors.secondaryLabel,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      _loadingOlder
                          ? 'Loading earlier messages…'
                          : 'Load earlier messages',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

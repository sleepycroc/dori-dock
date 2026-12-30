// allow: SIZE_OK — cohesive ThreadsScreen stateful widget owning Dori switcher, search query, section grouping, and live refresh
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/events.dart';
import '../../core/theme/dock_theme.dart';
import '../composer/composer.dart';
import 'thread_widgets.dart';

typedef OpenThreadCallback =
    Future<void> Function(
      BuildContext context, {
      required String profile,
      required String profileName,
      String? threadId,
      String? initialTitle,
    });

class ThreadsScreen extends StatefulWidget {
  const ThreadsScreen({
    super.key,
    required this.apiClient,
    this.onOpenThread,
    this.composerBuilder,
  });

  final BridgeApiClient apiClient;
  final OpenThreadCallback? onOpenThread;
  final Widget Function({
    required String profile,
    String? thread,
    required void Function(String threadId) onSent,
  })? composerBuilder;

  @override
  State<ThreadsScreen> createState() => _ThreadsScreenState();
}

class _ThreadsScreenState extends State<ThreadsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  StreamSubscription<BridgeEvent>? _eventsSub;
  Timer? _searchDebounce;

  List<ChatProfile> _profiles = const <ChatProfile>[];
  String? _selectedProfileId;
  List<ChatThread>? _threads;
  List<ChatView> _views = const <ChatView>[];
  String? _selectedViewId;
  String? _errorMessage;
  bool _loading = true;
  String _appliedQuery = '';
  bool _searchFocused = false;
  int _profileRevision = 0;
  int _threadsRevision = 0;

  ChatProfile? get _selectedProfile {
    final id = _selectedProfileId;
    if (id == null) return null;
    for (final profile in _profiles) {
      if (profile.id == id) return profile;
    }
    return _profiles.isNotEmpty ? _profiles.first : null;
  }

  /// The chosen view, else the Mac's default `main` view, else the first one.
  ChatView? get _selectedView {
    if (_views.isEmpty) return null;
    for (final id in [_selectedViewId, _defaultViewId]) {
      for (final view in _views) {
        if (view.id == id) return view;
      }
    }
    return _views.first;
  }

  static const String _defaultViewId = 'main';

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_handleSearchFocus);
    _eventsSub = widget.apiClient.events.listen(_handleEvent);
    unawaited(_loadProfilesAndThreads());
  }

  void _handleSearchFocus() {
    if (!mounted) return;
    setState(() {
      _searchFocused = _searchFocusNode.hasFocus;
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    unawaited(_eventsSub?.cancel());
    _searchFocusNode
      ..removeListener(_handleSearchFocus)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleEvent(BridgeEvent event) {
    if (event.type == 'resync') {
      unawaited(_loadProfilesAndThreads(silent: true));
      return;
    }
    if ((event.type == 'thread.changed' || event.type == 'thread.done')) {
      if (event.profile == null || event.profile == _selectedProfileId) {
        unawaited(_loadThreads(silent: true));
      }
    }
  }

  Future<void> _loadProfilesAndThreads({bool silent = false}) async {
    final rev = ++_profileRevision;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final res = await widget.apiClient.callChat(
        'profiles.list',
        const <String, dynamic>{},
      );
      if (!mounted || rev != _profileRevision) return;
      final rawProfiles = res['profiles'] as List<dynamic>? ?? const <dynamic>[];
      final profiles = rawProfiles
          .map(
            (item) =>
                ChatProfile.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList();

      String? chosenId;
      final savedId = widget.apiClient.settingsStore.loadSelectedProfile();
      if (savedId != null && profiles.any((s) => s.id == savedId)) {
        chosenId = savedId;
      } else if (_selectedProfileId != null &&
          profiles.any((s) => s.id == _selectedProfileId)) {
        chosenId = _selectedProfileId;
      } else {
        for (final profile in profiles) {
          if (profile.selected) {
            chosenId = profile.id;
            break;
          }
        }
        chosenId ??= profiles.isNotEmpty ? profiles.first.id : null;
      }

      if (chosenId != null) {
        unawaited(widget.apiClient.settingsStore.saveSelectedProfile(chosenId));
      }

      setState(() {
        _profiles = profiles;
        _switchProfile(chosenId);
      });

      if (chosenId == null) {
        setState(() {
          _threads = const <ChatThread>[];
          _loading = false;
        });
        return;
      }
      await _loadThreads(silent: silent);
    } on BridgeApiException catch (e) {
      if (!mounted || rev != _profileRevision) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on BridgeNetworkException catch (e) {
      if (!mounted || rev != _profileRevision) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on Object {
      if (!mounted || rev != _profileRevision) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Could not load conversations.';
      });
    }
  }

  Future<void> _loadThreads({bool silent = false}) async {
    final profileId = _selectedProfileId;
    if (profileId == null) return;
    final rev = ++_threadsRevision;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final query = _appliedQuery.trim();
      final params = <String, dynamic>{
        'profile': profileId,
        if (query.isNotEmpty) 'query': query,
      };
      final views = _fetchViews(profileId);
      final res = await widget.apiClient.callChat(
        'threads.list',
        params,
      );
      final loadedViews = await views;
      if (!mounted || rev != _threadsRevision || profileId != _selectedProfileId) {
        return;
      }
      final rawThreads = res['threads'] as List<dynamic>? ?? const <dynamic>[];
      final threads = rawThreads
          .map(
            (item) =>
                ChatThread.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList();
      setState(() {
        _threads = threads;
        if (loadedViews != null) _views = loadedViews;
        _loading = false;
        _errorMessage = null;
      });
    } on BridgeApiException catch (e) {
      if (!mounted || rev != _threadsRevision) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on BridgeNetworkException catch (e) {
      if (!mounted || rev != _threadsRevision) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on Object {
      if (!mounted || rev != _threadsRevision) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Could not load conversations.';
      });
    }
  }

  /// The profile's views, or null when they could not be loaded. A bridge that
  /// has no views keeps the status grouping, and a failed refresh keeps the
  /// views already shown.
  Future<List<ChatView>?> _fetchViews(String profileId) async {
    try {
      return await widget.apiClient.viewsList(profile: profileId);
    } on Object catch (error) {
      debugPrint('Could not load views for $profileId: $error');
      return null;
    }
  }

  void _selectView(String viewId) {
    final profileId = _selectedProfileId;
    if (profileId == null || viewId == _selectedView?.id) return;
    setState(() {
      _selectedViewId = viewId;
    });
    unawaited(
      widget.apiClient.settingsStore.saveSelectedView(profileId, viewId),
    );
  }

  void _switchProfile(String? profileId) {
    if (profileId == _selectedProfileId) return;
    _selectedProfileId = profileId;
    _selectedViewId = profileId == null
        ? null
        : widget.apiClient.settingsStore.loadSelectedView(profileId);
    _views = const <ChatView>[];
    _threads = null;
    _loading = true;
    _errorMessage = null;
  }

  Future<void> _selectProfile(String profileId) async {
    if (profileId == _selectedProfileId) return;
    unawaited(widget.apiClient.settingsStore.saveSelectedProfile(profileId));
    setState(() => _switchProfile(profileId));
    await _loadThreads();
  }

  void _onSearchChanged(String raw) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      _appliedQuery = raw;
      unawaited(_loadThreads(silent: true));
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _appliedQuery = '';
    });
    unawaited(_loadThreads(silent: true));
  }

  Future<void> _openThread(ChatThread? thread) async {
    final profile = _selectedProfile;
    if (profile == null) return;
    final opener = widget.onOpenThread;
    if (opener != null) {
      await opener(
        context,
        profile: profile.id,
        profileName: profile.name,
        threadId: thread?.id,
        initialTitle: thread?.displayTitle,
      );
      if (mounted) {
        await _loadThreads(silent: true);
      }
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (sheetContext) => _NewConversationFallbackScreen(
          profile: profile,
          composerBuilder: widget.composerBuilder,
          onSent: (threadId) {
            Navigator.of(sheetContext).pop();
          },
        ),
      ),
    );
    if (mounted) {
      await _loadThreads(silent: true);
    }
  }

  /// The list's sections as (header key, title, threads). A selected view
  /// shows its non-empty groups in order, titled by the view when a group has
  /// no title, and a search shows its results in one section, like the Mac.
  /// Without views the threads group by status.
  List<(String, String, List<ChatThread>)> _sectionsFor(
    List<ChatThread> list,
  ) {
    final view = _selectedView;
    if (view == null) {
      List<ChatThread> withStatus(ChatThreadStatus status) =>
          list.where((t) => t.status == status).toList();
      return [
        for (final status in ChatThreadStatus.values)
          if (withStatus(status) case final threads when threads.isNotEmpty)
            ('threads_section_${status.wireValue}', status.label, threads),
      ];
    }
    if (_appliedQuery.trim().isNotEmpty) {
      return [('threads_section_search', 'Search results', list)];
    }
    final byId = {for (final thread in list) thread.id: thread};
    return [
      for (final group in view.groups)
        if ([
          for (final id in group.threadIds) ?byId[id],
        ] case final threads when threads.isNotEmpty)
          (
            'threads_view_group_${group.id}',
            group.title ?? view.name,
            threads,
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final selectedProfile = _selectedProfile;
    final macName = widget.apiClient.pairing?.macName ?? 'Mac';

    return Scaffold(
      backgroundColor: colors.groupedBackground,
      appBar: AppBar(
        backgroundColor: colors.groupedBackground,
        title: _buildProfileTitle(colors, type, selectedProfile, macName),
        actions: [
          IconButton(
            tooltip: 'Paired devices',
            onPressed: () => Navigator.of(context).pushNamed('/devices'),
            icon: const Icon(CupertinoIcons.device_phone_portrait, size: 20),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
            icon: const Icon(CupertinoIcons.gear, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: _buildSidebarSearchField(colors, type),
            ),
            if (_views.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: ThreadViewSwitcher(
                  views: _views,
                  selectedViewId: _selectedView?.id,
                  onSelected: _selectView,
                ),
              ),
            Expanded(child: _buildThreadsBody(colors, type, selectedProfile)),
          ],
        ),
      ),
      floatingActionButton: selectedProfile == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('threads_new_conversation_button'),
              onPressed: () => _openThread(null),
              icon: const Icon(CupertinoIcons.square_pencil, size: 18),
              label: const Text('New conversation'),
            ),
    );
  }

  Widget _buildSidebarSearchField(DockColors colors, DockTypography type) {
    final borderColor = _searchFocused
        ? colors.composerFocusedBorder
        : colors.composerUnfocusedBorder;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryGroupedBackground,
        borderRadius: BorderRadius.circular(DockMetrics.searchFieldRadius),
        border: Border.all(color: borderColor),
      ),
      child: TextField(
        key: const Key('threads_search_field'),
        controller: _searchController,
        focusNode: _searchFocusNode,
        onChanged: _onSearchChanged,
        textInputAction: TextInputAction.search,
        style: type.callout.copyWith(color: colors.label),
        onSubmitted: (value) {
          _searchDebounce?.cancel();
          _appliedQuery = value;
          unawaited(_loadThreads());
        },
        decoration: InputDecoration(
          hintText: 'Search threads',
          hintStyle: type.callout.copyWith(color: colors.tertiaryLabel),
          prefixIcon: Icon(
            CupertinoIcons.search,
            size: 16,
            color: colors.secondaryLabel,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  onPressed: _clearSearch,
                  icon: Icon(
                    CupertinoIcons.xmark_circle_fill,
                    size: 16,
                    color: colors.secondaryLabel,
                  ),
                )
              : null,
          isDense: true,
          filled: false,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 9,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }

  Widget _buildProfileTitle(
    DockColors colors,
    DockTypography type,
    ChatProfile? selected,
    String fallbackTitle,
  ) {
    if (_profiles.isEmpty || selected == null) {
      return Text(fallbackTitle, style: type.headline);
    }
    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DoriAvatar(name: selected.name, size: DockMetrics.avatarSizeSmall),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            selected.name,
            overflow: TextOverflow.ellipsis,
            style: type.headline,
          ),
        ),
        if (_profiles.length > 1) ...[
          const SizedBox(width: 4),
          Icon(
            CupertinoIcons.chevron_up_chevron_down,
            size: 13,
            color: colors.secondaryLabel,
          ),
        ],
      ],
    );

    if (_profiles.length == 1) {
      return labelRow;
    }

    return PopupMenuButton<String>(
      key: const Key('dori_profile_switcher'),
      tooltip: 'Switch Dori',
      onSelected: _selectProfile,
      itemBuilder: (context) => [
        for (final profile in _profiles)
          PopupMenuItem<String>(
            key: Key('dori_profile_item_${profile.id}'),
            value: profile.id,
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: profile.id == selected.id
                      ? Icon(
                          CupertinoIcons.checkmark,
                          size: 15,
                          color: colors.accent,
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                DoriAvatar(name: profile.name, size: 20),
                const SizedBox(width: 8),
                Text(profile.name, style: type.body),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: DockMetrics.minTouchTarget,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: labelRow,
        ),
      ),
    );
  }

  Widget _buildThreadsBody(
    DockColors colors,
    DockTypography type,
    ChatProfile? selectedProfile,
  ) {
    if (_loading && _threads == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorMessage != null && _threads == null) {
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
                onPressed: _loadProfilesAndThreads,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (selectedProfile == null) {
      return RefreshIndicator(
        onRefresh: _loadProfilesAndThreads,
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.bubble_left_bubble_right,
                      size: 36,
                      color: colors.secondaryLabel,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Add a profile in dori-dock settings on your Mac.',
                      textAlign: TextAlign.center,
                      style: type.callout.copyWith(
                        color: colors.secondaryLabel,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final list = _threads ?? const <ChatThread>[];
    if (list.isEmpty) {
      final hasQuery = _appliedQuery.trim().isNotEmpty;
      return RefreshIndicator(
        onRefresh: _loadProfilesAndThreads,
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Center(
              child: Text(
                hasQuery ? 'No results.' : 'No conversations yet.',
                style: type.callout.copyWith(color: colors.secondaryLabel),
              ),
            ),
          ],
        ),
      );
    }

    final sections = _sectionsFor(list);
    if (sections.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadProfilesAndThreads,
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Center(
              child: Text(
                'No conversations in this view.',
                key: const Key('threads_view_no_threads'),
                style: type.callout.copyWith(color: colors.secondaryLabel),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadProfilesAndThreads,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
        children: [
          for (var s = 0; s < sections.length; s++) ...[
            if (s > 0) const SizedBox(height: 16),
            DockGroupedSection(
              header: '${sections[s].$2} (${sections[s].$3.length})',
              headerKey: Key(sections[s].$1),
              children: [
                for (final thread in sections[s].$3)
                  ThreadRowTile(
                    thread: thread,
                    onTap: () => _openThread(thread),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _NewConversationFallbackScreen extends StatelessWidget {
  const _NewConversationFallbackScreen({
    required this.profile,
    required this.onSent,
    this.composerBuilder,
  });

  final ChatProfile profile;
  final void Function(String threadId) onSent;
  final Widget Function({
    required String profile,
    String? thread,
    required void Function(String threadId) onSent,
  })? composerBuilder;

  @override
  Widget build(BuildContext context) {
    final builder = composerBuilder;
    final colors = context.dockColors;
    final type = context.dockTypography;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(title: const Text('New conversation')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: Text(
                  'Send a message to start a conversation.',
                  style: type.callout.copyWith(color: colors.secondaryLabel),
                ),
              ),
            ),
            if (builder != null)
              builder(profile: profile.id, thread: null, onSent: onSent)
            else
              Composer(
                profile: profile.id,
                onSent: onSent,
              ),
          ],
        ),
      ),
    );
  }
}

// allow: SIZE_OK — cohesive ThreadsScreen stateful widget owning Dori switcher, search query, section grouping, and live refresh
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/events.dart';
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
  StreamSubscription<BridgeEvent>? _eventsSub;
  Timer? _searchDebounce;

  List<ChatProfile> _profiles = const <ChatProfile>[];
  String? _selectedProfileId;
  List<ChatThread>? _threads;
  String? _errorMessage;
  bool _loading = true;
  String _appliedQuery = '';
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

  @override
  void initState() {
    super.initState();
    _eventsSub = widget.apiClient.events.listen(_handleEvent);
    unawaited(_loadProfilesAndThreads());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    unawaited(_eventsSub?.cancel());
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
        _selectedProfileId = chosenId;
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
      final res = await widget.apiClient.callChat(
        'threads.list',
        params,
      );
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

  Future<void> _selectProfile(String profileId) async {
    if (profileId == _selectedProfileId) return;
    await widget.apiClient.settingsStore.saveSelectedProfile(profileId);
    if (!mounted) return;
    setState(() {
      _selectedProfileId = profileId;
      _threads = null;
      _loading = true;
      _errorMessage = null;
    });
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedProfile = _selectedProfile;
    final macName = widget.apiClient.pairing?.macName ?? 'Mac';

    return Scaffold(
      appBar: AppBar(
        title: _buildProfileTitle(theme, selectedProfile, macName),
        actions: [
          IconButton(
            tooltip: 'Paired devices',
            onPressed: () => Navigator.of(context).pushNamed('/devices'),
            icon: const Icon(Icons.devices),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
            icon: const Icon(Icons.settings),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                key: const Key('threads_search_field'),
                controller: _searchController,
                onChanged: _onSearchChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: (value) {
                  _searchDebounce?.cancel();
                  _appliedQuery = value;
                  unawaited(_loadThreads());
                },
                decoration: InputDecoration(
                  hintText: 'Search conversations',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          onPressed: _clearSearch,
                          icon: const Icon(Icons.clear),
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.45),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(child: _buildThreadsBody(theme, selectedProfile)),
          ],
        ),
      ),
      floatingActionButton: selectedProfile == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('threads_new_conversation_button'),
              onPressed: () => _openThread(null),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('New conversation'),
            ),
    );
  }

  Widget _buildProfileTitle(
    ThemeData theme,
    ChatProfile? selected,
    String fallbackTitle,
  ) {
    if (_profiles.isEmpty || selected == null) {
      return Text(fallbackTitle);
    }
    if (_profiles.length == 1) {
      return Text(selected.name);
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
                Icon(
                  profile.id == selected.id ? Icons.check : null,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(profile.name),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                selected.name,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.unfold_more,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThreadsBody(ThemeData theme, ChatProfile? selectedProfile) {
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
                style: theme.textTheme.bodyMedium,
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
          children: const [
            SizedBox(height: 120),
            Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'Add a profile in dori-dock settings on your Mac.',
                  textAlign: TextAlign.center,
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
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final working = list
        .where((t) => t.status == ChatThreadStatus.working)
        .toList();
    final waiting = list
        .where((t) => t.status == ChatThreadStatus.waiting)
        .toList();
    final done = list.where((t) => t.status == ChatThreadStatus.done).toList();

    final sections = <(String, String, List<ChatThread>)>[
      if (working.isNotEmpty) ('working', 'Working', working),
      if (waiting.isNotEmpty) ('waiting', 'Waiting', waiting),
      if (done.isNotEmpty) ('done', 'Done', done),
    ];

    return RefreshIndicator(
      onRefresh: _loadProfilesAndThreads,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
        children: [
          for (var s = 0; s < sections.length; s++) ...[
            if (s > 0) const SizedBox(height: 18),
            Padding(
              key: Key('threads_section_${sections[s].$1}'),
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                '${sections[s].$2} (${sections[s].$3.length})',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (var i = 0; i < sections[s].$3.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              ThreadRowTile(
                thread: sections[s].$3[i],
                onTap: () => _openThread(sections[s].$3[i]),
              ),
            ],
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
    return Scaffold(
      appBar: AppBar(title: const Text('New conversation')),
      body: SafeArea(
        child: Column(
          children: [
            const Expanded(
              child: Center(child: Text('Send a message to start a conversation.')),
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

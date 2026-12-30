// allow: SIZE_OK — root widget owning theme, routes and which thread is open
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/api_client.dart';
import 'core/chat_models.dart';
import 'core/demo_mode.dart';
import 'core/theme/dock_theme.dart';
import 'features/devices/devices_screen.dart';
import 'features/pairing/pairing_screen.dart';
import 'features/push/push_controller.dart';
import 'features/push/push_payload.dart';
import 'features/settings/settings_screen.dart';
import 'features/threads/threads_screen.dart';
import 'features/voice/voice_thread_session_screen.dart';

class DoriDockApp extends StatefulWidget {
  const DoriDockApp({
    super.key,
    required this.apiClient,
    this.pushController,
    this.initialRouteOverride,
  });

  final BridgeApiClient apiClient;
  final PushNotificationController? pushController;
  final String? initialRouteOverride;

  static const String routeHome = '/';
  static const String routePairing = '/pairing';
  static const String routeDevices = '/devices';
  static const String routeSettings = '/settings';
  static const String routeDemoThread = '/demo/thread';
  static const String routeDemoComposer = '/demo/composer';
  static const String routeDemoVoice = '/demo/voice';

  @override
  State<DoriDockApp> createState() => _DoriDockAppState();
}

class _DoriDockAppState extends State<DoriDockApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late BridgeConnectionPhase _lastPhase;
  (String profile, String threadId)? _openThread;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastPhase = widget.apiClient.phase;
    widget.apiClient.addListener(_handleClientChange);
    widget.pushController?.addListener(_openTappedThread);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openTappedThread());
  }

  @override
  void didUpdateWidget(covariant DoriDockApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.apiClient, widget.apiClient)) {
      oldWidget.apiClient.removeListener(_handleClientChange);
      _lastPhase = widget.apiClient.phase;
      widget.apiClient.addListener(_handleClientChange);
    }
    if (!identical(oldWidget.pushController, widget.pushController)) {
      oldWidget.pushController?.removeListener(_openTappedThread);
      widget.pushController?.addListener(_openTappedThread);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.apiClient.removeListener(_handleClientChange);
    widget.pushController?.removeListener(_openTappedThread);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.apiClient.onAppResumed();
      unawaited(widget.pushController?.sync());
    } else if (state == AppLifecycleState.paused) {
      widget.apiClient.onAppPaused();
    }
  }

  void _handleClientChange() {
    final currentPhase = widget.apiClient.phase;
    if (_lastPhase != currentPhase) {
      _lastPhase = currentPhase;
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      _openTappedThread();
    }
  }

  /// Opens the thread of a tapped notification. Until the app is paired and on
  /// screen the controller keeps it, and the next change tries again.
  void _openTappedThread() {
    final navigator = _navigatorKey.currentState;
    if (!mounted ||
        navigator == null ||
        widget.apiClient.phase != BridgeConnectionPhase.paired) {
      return;
    }
    final route = widget.pushController?.takePendingRoute();
    if (route == null || _openThread == (route.profile, route.threadId)) {
      return;
    }
    navigator.popUntil((route) => route.isFirst);
    unawaited(_pushTappedThread(navigator, route));
  }

  Future<void> _pushTappedThread(
    NavigatorState navigator,
    PushThreadRoute route,
  ) async {
    final thread = (route.profile, route.threadId);
    _openThread = thread;
    final profileName = await _profileName(route.profile);
    if (!mounted ||
        _openThread != thread ||
        widget.apiClient.phase != BridgeConnectionPhase.paired) {
      return;
    }
    await _pushThread(
      navigator,
      profile: route.profile,
      profileName: profileName,
      threadId: route.threadId,
    );
  }

  /// The name of [profileId], or null when the Mac cannot be asked or does not
  /// know it, so the thread falls back to the default name.
  Future<String?> _profileName(String profileId) async {
    final Map<String, dynamic> res;
    try {
      res = await widget.apiClient.callChat(
        'profiles.list',
        const <String, dynamic>{},
      );
    } on BridgeApiException {
      return null;
    } on BridgeNetworkException {
      return null;
    }
    final rawProfiles = res['profiles'] as List<dynamic>? ?? const <dynamic>[];
    for (final item in rawProfiles) {
      final profile = ChatProfile.fromJson(
        Map<String, dynamic>.from(item as Map),
      );
      if (profile.id == profileId) return profile.name;
    }
    return null;
  }

  Future<void> _pushThread(
    NavigatorState navigator, {
    required String profile,
    String? profileName,
    String? threadId,
    String? initialTitle,
  }) async {
    final thread = threadId == null ? null : (profile, threadId);
    _openThread = thread;
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => VoiceThreadSessionScreen(
          apiClient: widget.apiClient,
          profile: profile,
          profileName: profileName,
          threadId: threadId,
          initialTitle: initialTitle,
        ),
      ),
    );
    if (_openThread == thread) {
      _openThread = null;
    }
  }

  Widget _storageRetry() {
    final client = widget.apiClient;
    return Builder(
      builder: (context) {
        final colors = context.dockColors;
        final type = context.dockTypography;
        return Scaffold(
          backgroundColor: colors.groupedBackground,
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      client.unpairedNotice ??
                          'Could not read the saved connection.',
                      textAlign: TextAlign.center,
                      style: type.callout.copyWith(
                        color: colors.secondaryLabel,
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () => client.initialize(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openThreadFromHome(
    BuildContext context, {
    required String profile,
    required String profileName,
    String? threadId,
    String? initialTitle,
  }) {
    return _pushThread(
      Navigator.of(context),
      profile: profile,
      profileName: profileName,
      threadId: threadId,
      initialTitle: initialTitle,
    );
  }

  Widget? _buildDebugDemoOverride(String? override) {
    Widget? screen;
    assert(() {
      if (!isDebugDemoEnabled || override == null) return true;
      if (override == DoriDockApp.routeDemoThread) {
        screen = VoiceThreadSessionScreen(
          apiClient: widget.apiClient,
          profile: 'work',
          profileName: 'Work Dori',
          threadId: '4F0C2B9A',
          initialTitle: 'Fix the login bug',
        );
      } else if (override == DoriDockApp.routeDemoComposer) {
        screen = VoiceThreadSessionScreen(
          apiClient: widget.apiClient,
          profile: 'work',
          profileName: 'Work Dori',
          threadId: null,
          initialAttachments: const [DemoBridgeApiClient.sampleDraftBlob],
        );
      } else if (override == DoriDockApp.routeDemoVoice) {
        screen = VoiceThreadSessionScreen(
          apiClient: widget.apiClient,
          profile: 'work',
          profileName: 'Work Dori',
          threadId: '4F0C2B9A',
          initialTitle: 'Fix the login bug',
          speechInput: DemoSpeechInput(),
          speechOutput: const DemoSpeechOutput(),
          autoStartVoiceConversation: true,
        );
      }
      return true;
    }());
    return screen;
  }

  Widget _buildRootScreen() {
    if (widget.apiClient.cleanupPending) return _storageRetry();
    final override = widget.initialRouteOverride;
    final demoScreen = _buildDebugDemoOverride(override);
    if (demoScreen != null) {
      return demoScreen;
    }
    if (override == DoriDockApp.routeSettings) {
      return SettingsScreen(
        apiClient: widget.apiClient,
        pushController: widget.pushController,
      );
    }
    if (override == DoriDockApp.routeDevices) {
      return DevicesScreen(apiClient: widget.apiClient);
    }
    if (override == DoriDockApp.routePairing) {
      return PairingScreen(apiClient: widget.apiClient);
    }

    return switch (widget.apiClient.phase) {
      BridgeConnectionPhase.storageError => _storageRetry(),
      BridgeConnectionPhase.initializing => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      BridgeConnectionPhase.unpaired => PairingScreen(
        apiClient: widget.apiClient,
      ),
      BridgeConnectionPhase.paired => ThreadsScreen(
        apiClient: widget.apiClient,
        onOpenThread: _openThreadFromHome,
      ),
    };
  }

  Route<dynamic> _onGenerateRoute(RouteSettings settings) {
    final demoRoute = _buildDebugDemoOverride(settings.name);
    if (demoRoute != null) {
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => demoRoute,
      );
    }
    return switch (settings.name) {
      DoriDockApp.routeDevices => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => DevicesScreen(apiClient: widget.apiClient),
      ),
      DoriDockApp.routeSettings => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => SettingsScreen(
          apiClient: widget.apiClient,
          pushController: widget.pushController,
        ),
      ),
      DoriDockApp.routePairing => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => PairingScreen(apiClient: widget.apiClient),
      ),
      _ => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => ListenableBuilder(
          listenable: widget.apiClient,
          builder: (_, _) => _buildRootScreen(),
        ),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'dori-dock',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigatorKey,
      theme: DockTheme.light(),
      darkTheme: DockTheme.dark(),
      onGenerateRoute: _onGenerateRoute,
    );
  }
}

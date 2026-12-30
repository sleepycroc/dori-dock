// allow: SIZE_OK — cohesive SettingsScreen widget for voice preferences and device management
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/demo_mode.dart';
import '../../core/settings_store.dart';
import '../../core/theme/dock_theme.dart';
import '../devices/disconnect_self.dart';
import '../push/push_controller.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.apiClient,
    this.pushController,
    this.onOpenDevices,
  });

  final BridgeApiClient apiClient;
  final PushNotificationController? pushController;
  final VoidCallback? onOpenDevices;

  static const List<(String, String)> supportedSpeechLocales = [
    ('ko-KR', 'Korean (KR)'),
    ('en-US', 'English (US)'),
    ('ja-JP', 'Japanese (JP)'),
  ];

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late AppSettings _settings;
  bool _disconnecting = false;

  @override
  void initState() {
    super.initState();
    _settings = widget.apiClient.settingsStore.load();
    final push = widget.pushController;
    if (push != null) {
      unawaited(push.sync());
    }
  }

  Future<void> _updateLocale(String? locale) async {
    if (locale == null) {
      return;
    }
    await widget.apiClient.settingsStore.setSpeechLocale(locale);
    if (!mounted) {
      return;
    }
    setState(() {
      _settings = _settings.copyWith(speechLocale: locale);
    });
  }

  Future<void> _updateReadRepliesAloud(bool enabled) async {
    await widget.apiClient.settingsStore.setReadRepliesAloud(enabled);
    if (!mounted) {
      return;
    }
    setState(() {
      _settings = _settings.copyWith(readRepliesAloud: enabled);
    });
  }

  Future<void> _updateAutoSend(bool enabled) async {
    await widget.apiClient.settingsStore.setAutoSendOnSpeechPause(enabled);
    if (!mounted) {
      return;
    }
    setState(() {
      _settings = _settings.copyWith(autoSendOnSpeechPause: enabled);
    });
  }

  Future<void> _confirmDisconnectThisDevice() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final dialogColors = dialogContext.dockColors;
        return AlertDialog(
          title: const Text('Disconnect this device'),
          content: const Text(
            'Disconnect this device? This will delete saved keys and cached files.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: dialogColors.error,
                foregroundColor: dialogColors.onAccent,
              ),
              child: const Text('Disconnect'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }
    final pairing = widget.apiClient.pairing;
    if (pairing == null) return;

    setState(() {
      _disconnecting = true;
    });

    try {
      await widget.apiClient.revokeDevice(pairing.deviceId, isCurrent: true);
    } on BridgeNetworkException {
      if (!mounted) return;
      setState(() => _disconnecting = false);
      await confirmLocalErase(context, widget.apiClient);
    } finally {
      if (mounted && _disconnecting) {
        setState(() {
          _disconnecting = false;
        });
      }
    }
  }

  void _openDevices() {
    final callback = widget.onOpenDevices;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).pushNamed('/devices');
  }

  Widget? _buildPushStatusSection(DockColors colors) {
    final push = widget.pushController;
    if (push == null) {
      return null;
    }
    return ListenableBuilder(
      listenable: push,
      builder: (context, _) {
        final statusMessage = push.statusMessage;
        var showDebugPrompt = false;
        assert(() {
          showDebugPrompt = isDebugDemoEnabled;
          return true;
        }());
        if (statusMessage == null && !showDebugPrompt) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: DockGroupedSection(
            header: 'Notifications',
            children: [
              if (statusMessage != null)
                ListTile(
                  key: const Key('settings_push_status_tile'),
                  leading: Icon(
                    CupertinoIcons.bell_slash,
                    size: 20,
                    color: colors.secondaryLabel,
                  ),
                  title: Text(statusMessage),
                ),
              if (showDebugPrompt)
                ListTile(
                  key: const Key('settings_debug_request_push_permission'),
                  leading: Icon(
                    CupertinoIcons.bell,
                    size: 20,
                    color: colors.accent,
                  ),
                  title: const Text('Allow notifications'),
                  onTap: push.requestPermission,
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final pairing = widget.apiClient.pairing;
    final currentLocale =
        SettingsScreen.supportedSpeechLocales.any(
          (entry) => entry.$1 == _settings.speechLocale,
        )
        ? _settings.speechLocale
        : 'ko-KR';

    return Scaffold(
      backgroundColor: colors.groupedBackground,
      appBar: AppBar(
        backgroundColor: colors.groupedBackground,
        title: const Text('Settings'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (pairing != null) ...[
              DockGroupedSection(
                header: 'Connection',
                children: [
                  ListTile(
                    leading: Icon(
                      CupertinoIcons.desktopcomputer,
                      size: 20,
                      color: colors.accent,
                    ),
                    title: Text(
                      pairing.macName,
                      style: type.body.copyWith(fontWeight: FontWeight.w500),
                    ),
                    subtitle: Text('Keep paired: ${pairing.retention.label}'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
            ],
            ?_buildPushStatusSection(colors),
            DockGroupedSection(
              header: 'Voice chat',
              children: [
                ListTile(
                  title: const Text('Speech language'),
                  trailing: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      key: const Key('settings_speech_locale_dropdown'),
                      value: currentLocale,
                      dropdownColor: colors.secondaryGroupedBackground,
                      style: type.callout.copyWith(
                        color: colors.secondaryLabel,
                      ),
                      icon: Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Icon(
                          CupertinoIcons.chevron_up_chevron_down,
                          size: 13,
                          color: colors.secondaryLabel,
                        ),
                      ),
                      onChanged: _updateLocale,
                      items: [
                        for (final (code, label)
                            in SettingsScreen.supportedSpeechLocales)
                          DropdownMenuItem<String>(
                            value: code,
                            child: Text(
                              label,
                              style: type.body.copyWith(color: colors.label),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SwitchListTile(
                  key: const Key('settings_read_aloud_switch'),
                  title: const Text('Read replies aloud'),
                  value: _settings.readRepliesAloud,
                  onChanged: _updateReadRepliesAloud,
                ),
                SwitchListTile(
                  key: const Key('settings_auto_send_switch'),
                  title: const Text('Send automatically when I stop talking'),
                  value: _settings.autoSendOnSpeechPause,
                  onChanged: _updateAutoSend,
                ),
              ],
            ),
            const SizedBox(height: 20),
            DockGroupedSection(
              header: 'Manage devices',
              children: [
                ListTile(
                  key: const Key('settings_open_devices_tile'),
                  title: const Text('Paired devices'),
                  trailing: Icon(
                    CupertinoIcons.chevron_right,
                    size: 15,
                    color: colors.tertiaryLabel,
                  ),
                  onTap: _openDevices,
                ),
                ListTile(
                  key: const Key('settings_disconnect_self_tile'),
                  title: Text(
                    'Disconnect this device',
                    style: type.body.copyWith(color: colors.error),
                  ),
                  trailing: _disconnecting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: _disconnecting ? null : _confirmDisconnectThisDevice,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

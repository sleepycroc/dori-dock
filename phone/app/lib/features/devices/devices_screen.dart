// allow: SIZE_OK — cohesive DevicesScreen widget with live refresh and revoke confirmation
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';
import 'disconnect_self.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.apiClient});

  final BridgeApiClient apiClient;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<DeviceInfo>? _devices;
  String? _errorMessage;
  bool _loading = true;
  String? _revokingDeviceId;
  StreamSubscription<List<DeviceInfo>>? _eventsSub;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _eventsSub = widget.apiClient.deviceUpdates.listen(_showDevices);
    unawaited(_loadDevices());
  }

  @override
  void dispose() {
    unawaited(_eventsSub?.cancel());
    super.dispose();
  }

  void _showDevices(List<DeviceInfo> devices) {
    _revision++;
    setState(() {
      _devices = devices;
      _loading = false;
      _errorMessage = null;
    });
  }

  Future<void> _loadDevices({bool silent = false}) async {
    final revision = ++_revision;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final list = await widget.apiClient.listDevices();
      if (mounted && revision == _revision) _showDevices(list);
    } on BridgeApiException catch (e) {
      if (!mounted || revision != _revision) {
        return;
      }
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on BridgeNetworkException catch (e) {
      if (!mounted || revision != _revision) {
        return;
      }
      setState(() {
        _loading = false;
        _errorMessage = e.message;
      });
    } on Object {
      if (!mounted || revision != _revision) {
        return;
      }
      setState(() {
        _loading = false;
        _errorMessage = 'Could not load devices.';
      });
    }
  }

  Future<void> _confirmAndDisconnect(DeviceInfo device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final dialogColors = dialogContext.dockColors;
        return AlertDialog(
          title: const Text('Disconnect'),
          content: Text(
            device.current
                ? 'Disconnect this device? You will need to pair it again on your Mac.'
                : 'Disconnect “${device.name}”?',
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

    setState(() {
      _revokingDeviceId = device.id;
    });

    try {
      await widget.apiClient.revokeDevice(device.id, isCurrent: device.current);
      if (!mounted || device.current) return;
      await _loadDevices(silent: true);
    } on BridgeApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } on BridgeNetworkException catch (e) {
      if (mounted && device.current) {
        setState(() => _revokingDeviceId = null);
        await confirmLocalErase(context, widget.apiClient);
        return;
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _revokingDeviceId = null;
        });
      }
    }
  }

  static String _platformLabel(String platform) {
    return switch (platform) {
      'ios' => 'iPhone',
      'android' => 'Android',
      _ => 'Other device',
    };
  }

  static String _formatTimestamp(DateTime utcTime) {
    final local = utcTime.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}.${two(local.month)}.${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    return Scaffold(
      backgroundColor: colors.groupedBackground,
      appBar: AppBar(
        backgroundColor: colors.groupedBackground,
        title: const Text('Paired devices'),
      ),
      body: _buildBody(colors, type),
    );
  }

  Widget _buildBody(DockColors colors, DockTypography type) {
    if (_loading && _devices == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && _devices == null) {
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
                onPressed: _loadDevices,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final list = _devices ?? const <DeviceInfo>[];
    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadDevices,
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Center(
              child: Text(
                'No paired devices.',
                style: type.callout.copyWith(color: colors.secondaryLabel),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadDevices,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          DockGroupedSection(
            header: 'Devices (${list.length})',
            children: [
              for (final device in list)
                _buildDeviceRow(colors, type, device),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceRow(
    DockColors colors,
    DockTypography type,
    DeviceInfo device,
  ) {
    final isRevoking = _revokingDeviceId == device.id;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              CupertinoIcons.device_phone_portrait,
              size: 20,
              color: device.current ? colors.accent : colors.secondaryLabel,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      device.name,
                      style: type.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (device.current)
                      DockCapsuleBadge(
                        label: 'This device',
                        tint: colors.accent,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${_platformLabel(device.platform)} · '
                  'Last connected ${_formatTimestamp(device.lastSeenAt)}',
                  style: type.caption.copyWith(color: colors.secondaryLabel),
                ),
                const SizedBox(height: 2),
                Text(
                  'Keep paired: ${device.retention.label}',
                  style: type.caption.copyWith(color: colors.secondaryLabel),
                ),
              ],
            ),
          ),
          TextButton(
            key: Key('disconnect_device_${device.id}'),
            onPressed: isRevoking ? null : () => _confirmAndDisconnect(device),
            style: TextButton.styleFrom(
              foregroundColor: colors.error,
            ),
            child: isRevoking
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Disconnect'),
          ),
        ],
      ),
    );
  }
}

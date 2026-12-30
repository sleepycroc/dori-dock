// allow: SIZE_OK — cohesive PairingScreen stateful form widget and retention selector
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/device_platform.dart';
import '../../core/pairing_link.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';
import 'qr_scan_screen.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({
    super.key,
    required this.apiClient,
    this.initialDeviceName,
    this.platformOverride,
    this.onOpenQrScanner,
  });

  final BridgeApiClient apiClient;
  final String? initialDeviceName;
  final String? platformOverride;
  final Future<String?> Function(BuildContext context)? onOpenQrScanner;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final TextEditingController _linkController = TextEditingController();
  final TextEditingController _deviceNameController = TextEditingController();

  RetentionPolicy _selectedRetention = RetentionPolicy.idle30Days;
  String _platform = 'other';
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final initialName = widget.initialDeviceName;
    final platformOverride = widget.platformOverride;
    if (initialName != null && initialName.trim().isNotEmpty) {
      _deviceNameController.text = initialName.trim();
    }
    if (platformOverride != null) {
      _platform = platformOverride;
    }
    if (initialName == null || platformOverride == null) {
      unawaited(_loadPlatformDefaults());
    }
  }

  Future<void> _loadPlatformDefaults() async {
    final detected = await DevicePlatformInfo.detect();
    if (!mounted) {
      return;
    }
    setState(() {
      if (widget.platformOverride == null) {
        _platform = detected.platform;
      }
      if (_deviceNameController.text.trim().isEmpty) {
        _deviceNameController.text = detected.defaultDeviceName;
      }
    });
  }

  @override
  void dispose() {
    _linkController.dispose();
    _deviceNameController.dispose();
    super.dispose();
  }

  Future<void> _scanQr() async {
    final customScanner = widget.onOpenQrScanner;
    final scanned = customScanner != null
        ? await customScanner(context)
        : await Navigator.of(context).push<String>(
            MaterialPageRoute<String>(
              builder: (_) => const QrScanScreen(),
            ),
          );
    if (!mounted || scanned == null || scanned.trim().isEmpty) {
      return;
    }
    setState(() {
      _linkController.text = scanned.trim();
      _errorMessage = null;
    });
  }

  Future<void> _pasteFromClipboard() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim();
    if (!mounted || text == null || text.isEmpty) {
      return;
    }
    setState(() {
      _linkController.text = text;
      _errorMessage = null;
    });
  }

  Future<void> _submitPairing() async {
    if (_submitting) {
      return;
    }

    widget.apiClient.clearUnpairedNotice();
    final deviceName = _deviceNameController.text.trim();
    if (deviceName.isEmpty) {
      setState(() {
        _errorMessage = 'Enter a device name.';
      });
      return;
    }

    final PairingLink parsedLink;
    try {
      parsedLink = PairingLink.parse(_linkController.text);
    } on PairingLinkException catch (e) {
      setState(() {
        _errorMessage = e.message;
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      await widget.apiClient.pair(
        PairSubmission(
          link: parsedLink,
          deviceName: deviceName,
          platform: _platform,
          retention: _selectedRetention,
        ),
      );
    } on BridgeApiException catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.message;
        });
      }
    } on BridgeNetworkException catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.message;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _errorMessage = 'An unexpected error occurred while pairing.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final notice = widget.apiClient.unpairedNotice;
    final activeError = _errorMessage ?? notice;

    return Scaffold(
      backgroundColor: colors.groupedBackground,
      appBar: AppBar(
        backgroundColor: colors.groupedBackground,
        title: const Text('Connect to Mac'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(
                'Scan the QR code or paste the pairing link from your Mac.',
                style: type.callout.copyWith(color: colors.secondaryLabel),
              ),
            ),
            DockGroupedSection(
              header: 'Mac connection',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                  child: OutlinedButton.icon(
                    key: const Key('pairing_qr_scan_button'),
                    onPressed: _submitting ? null : _scanQr,
                    icon: const Icon(CupertinoIcons.qrcode_viewfinder, size: 19),
                    label: const Text('Scan QR code'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        DockMetrics.minTouchTarget,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: TextField(
                    key: const Key('pairing_link_field'),
                    controller: _linkController,
                    enabled: !_submitting,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    minLines: 1,
                    maxLines: 3,
                    style: type.body.copyWith(color: colors.label),
                    decoration: InputDecoration(
                      labelText: 'Pairing link',
                      hintText: 'dori-dock://pair?v=1&...',
                      isDense: true,
                      suffixIcon: IconButton(
                        tooltip: 'Paste',
                        onPressed: _submitting ? null : _pasteFromClipboard,
                        icon: Icon(
                          CupertinoIcons.doc_on_clipboard,
                          size: 18,
                          color: colors.secondaryLabel,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: TextField(
                    key: const Key('pairing_device_name_field'),
                    controller: _deviceNameController,
                    enabled: !_submitting,
                    textInputAction: TextInputAction.done,
                    maxLength: 100,
                    style: type.body.copyWith(color: colors.label),
                    decoration: const InputDecoration(
                      labelText: 'Device name',
                      isDense: true,
                      counterText: '',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            RadioGroup<RetentionPolicy>(
              groupValue: _selectedRetention,
              onChanged: (value) {
                if (_submitting || value == null) {
                  return;
                }
                setState(() {
                  _selectedRetention = value;
                });
              },
              child: DockGroupedSection(
                header: 'Keep paired',
                children: [
                  for (final option in RetentionPolicy.options)
                    RadioListTile<RetentionPolicy>(
                      value: option,
                      enabled: !_submitting,
                      dense: true,
                      title: Text(option.label, style: type.body),
                    ),
                ],
              ),
            ),
            if (activeError != null) ...[
              const SizedBox(height: 16),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(
                    DockMetrics.groupedSectionRadius,
                  ),
                  border: Border.all(
                    color: colors.error.withValues(alpha: 0.3),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        CupertinoIcons.exclamationmark_triangle,
                        size: 16,
                        color: colors.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          activeError,
                          key: const Key('pairing_error_text'),
                          style: type.callout.copyWith(color: colors.error),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('pairing_connect_button'),
              onPressed: _submitting ? null : _submitPairing,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              child: _submitting
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.onAccent,
                      ),
                    )
                  : const Text('Connect'),
            ),
          ],
        ),
      ),
    );
  }
}

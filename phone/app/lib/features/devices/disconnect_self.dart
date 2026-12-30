import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/theme/dock_theme.dart';

Future<void> confirmLocalErase(
  BuildContext context,
  BridgeApiClient client,
) async {
  final pairing = client.pairing;
  if (pairing == null) return;
  final erase = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('Could not disconnect'),
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(BridgeNetworkException.disconnectFailed),
          SizedBox(height: 12),
          Text(
            'If removed only from this phone, the device will still appear on your Mac. '
            'The app will disconnect automatically when it can reach that Mac again.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: dialog.dockColors.error,
          ),
          child: const Text('Remove from this phone only'),
        ),
      ],
    ),
  );
  if (erase == true && context.mounted && client.pairing == pairing) {
    await client.eraseLocally();
  }
}

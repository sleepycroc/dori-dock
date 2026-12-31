import 'dart:async';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/draft_store.dart';
import 'pending_send.dart';

String? draftPairing(BridgeApiClient client) {
  final pairing = client.pairing;
  return pairing?.pairingId ?? pairing?.deviceId;
}

/// Start every replay before the first frame, without blocking the app on
/// an offline Mac. The store keeps the field pending until a receipt arrives.
void resumeDraftSends(BridgeApiClient client) {
  final store = client.settingsStore.drafts;
  for (final send in store.pending) {
    if (draftPairing(client) != send.pairingId) continue;
    unawaited(_resume(client, send));
  }
}

Future<void> _resume(BridgeApiClient client, DraftSend send) async {
  final store = client.settingsStore.drafts;
  try {
    final pending = dispatchDraft(client, send);
    await confirmDraft(pending, send);
    store.finish(send, confirmed: true);
  } on Object {
    // The original process may already have seen success. Never turn an
    // ambiguous recovery failure into an editable, newly identified send.
    store.bindRetry(send, () => unawaited(_resume(client, send)));
  }
}

PendingSend dispatchDraft(BridgeApiClient client, DraftSend send) {
  final pending = PendingSend.toThread(
    apiClient: client,
    profile: send.target.profile,
    thread: send.target.thread,
    text: send.text.trim(),
    source: send.source,
    attachments: send.files,
    idempotencyKey: send.messageId,
    pairingId: send.pairingId,
  );
  client.settingsStore.drafts.bindRetry(send, pending.retryNow);
  return pending;
}

Future<ChatSendResult> confirmDraft(PendingSend pending, DraftSend send) async {
  final result = await pending.result;
  if (result.messageId.toLowerCase() != send.messageId.toLowerCase()) {
    throw StateError('Receipt does not match the submitted message');
  }
  return result;
}

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/draft_store.dart';
import '../../core/pairing_state.dart';
import '../voice/voice_conversation_controller.dart';
import 'draft_delivery.dart';
import 'pending_send.dart';

/// One attached file. Attaching equal files gives one entry each, so [id] and
/// not the blob tells them apart.
class DraftAttachment {
  const DraftAttachment(this.id, this.blob);

  final int id;
  final BlobMetadata blob;
}

class ComposerDraftController {
  ComposerDraftController({
    required this.apiClient,
    required String profile,
    String? thread,
    this.onSendStateChanged,
    String Function()? uuidGenerator,
  }) : _key = (profile: profile, thread: thread),
       _uuidGenerator = uuidGenerator ?? generateUuidV4,
       _idempotencyKey = (uuidGenerator ?? generateUuidV4)();

  final BridgeApiClient apiClient;
  DraftKey _key;
  DraftKey get key => _key;
  String get profile => _key.profile;
  String? get thread => _key.thread;
  DraftStore get store => apiClient.settingsStore.drafts;
  final void Function()? onSendStateChanged;
  final String Function() _uuidGenerator;

  String _idempotencyKey;
  DraftSend? _attempt;
  bool _disposed = false;
  String _source = 'text';
  List<DraftAttachment> _attachments = const [];
  int _nextAttachmentId = 0;
  bool _sending = false;
  PendingSend? _pendingSend;
  bool _uploading = false;
  String? _errorMessage;

  String get idempotencyKey => _idempotencyKey;
  String get text => store.read(_key);
  String get source => _source;
  List<DraftAttachment> get attachments =>
      List<DraftAttachment>.unmodifiable(_attachments);
  bool get sending => _sending || store.pendingAt(_key) != null;
  bool get waitingForConnection =>
      _sending ? _pendingSend?.waiting ?? false : store.pendingAt(_key) != null;
  bool get uploading => _uploading;
  String? get errorMessage => _errorMessage;

  bool get canSubmit =>
      !sending &&
      !_uploading &&
      (text.trim().isNotEmpty || _attachments.isNotEmpty);

  void updateTextFromKeyboard(String next) {
    if (next == text) return;
    store.set(_key, next);
    if (next.trim().isEmpty && _attachments.isEmpty) {
      _source = 'text';
    }
    _errorMessage = null;
  }

  void setDictatedText(String dictated) {
    final trimmed = dictated.trim();
    if (trimmed.isEmpty) return;
    store.set(
      _key,
      text.trim().isEmpty ? trimmed : '${text.trimRight()} $trimmed',
    );
    _source = 'voice';
    _errorMessage = null;
  }

  void addUploadedBlob(BlobMetadata blob) {
    _attachments = [..._attachments, DraftAttachment(_nextAttachmentId++, blob)];
    _errorMessage = null;
  }

  void removeAttachment(int id) {
    _attachments = [for (final file in _attachments) if (file.id != id) file];
  }

  void setUploading(bool value) {
    _uploading = value;
  }

  void setError(String? message) {
    _errorMessage = message;
  }

  void retryNow() {
    final send = store.pendingAt(_key);
    if (send != null) store.retry(send);
  }

  void dispose() {
    _disposed = true;
    // The store owns the durable request, including reconnects after a pop.
  }

  void retarget(String? threadId) {
    final next = (profile: profile, thread: threadId);
    store.retarget(_key, next, text);
    _key = next;
  }

  /// The receiver can journal delivery before reporting a history error.
  /// Compare the content at retry time, including edits undone before retry.
  Future<ChatSendResult> submit() async {
    if (!canSubmit) {
      throw StateError('Draft cannot be submitted while empty or busy');
    }
    final files = [for (final attachment in _attachments) attachment.blob];
    final pairing = draftPairing(apiClient);
    if (pairing == null) throw StateError('No Mac is paired');
    final previous = _attempt;
    if (previous != null &&
        (previous.pairingId != pairing || !previous.matches(text, files))) {
      _idempotencyKey = _uuidGenerator();
    }
    final send = _attempt = DraftSend(
      target: _key,
      messageId: _idempotencyKey,
      pairingId: pairing,
      draft: store.capture(_key),
      source: _source,
      files: files,
    );
    _sending = true;
    _errorMessage = null;

    try {
      await store.begin(send);
      final pending = _pendingSend = dispatchDraft(apiClient, send);
      pending.addListener(() {
        if (!_disposed) onSendStateChanged?.call();
      });
      final result = await confirmDraft(pending, send);
      store.finish(send, confirmed: true);
      if (_disposed) return result;
      retarget(result.threadId);
      _resetForNextDraft();
      return result;
    } on BridgeApiException catch (e) {
      store.finish(send, confirmed: false);
      _errorMessage = e.message;
      rethrow;
    } on Object {
      store.finish(send, confirmed: false);
      _errorMessage = 'Message not sent.';
      rethrow;
    } finally {
      _sending = false;
      _pendingSend = null;
    }
  }

  void discard() {
    store.set(_key, '');
    _resetForNextDraft();
  }

  void _resetForNextDraft() {
    _source = 'text';
    _attachments = const [];
    _attempt = null;
    _errorMessage = null;
    _idempotencyKey = _uuidGenerator();
  }
}

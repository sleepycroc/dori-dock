import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/draft_store.dart';
import '../../core/pairing_state.dart';
import '../voice/voice_conversation_controller.dart';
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
  ({DraftSnapshot? draft, List<DraftAttachment> files})? _attempt;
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
  bool get sending => _sending;
  bool get waitingForConnection => _pendingSend?.waiting ?? false;
  bool get uploading => _uploading;
  String? get errorMessage => _errorMessage;

  bool get canSubmit =>
      !_sending &&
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

  void retryNow() => _pendingSend?.retryNow();

  void dispose() {
    _disposed = true;
    _pendingSend?.cancel();
  }

  void retarget(String? threadId) {
    final next = (profile: profile, thread: threadId);
    store.retarget(_key, next, text);
    _key = next;
  }

  /// The receiver can journal delivery before reporting a history error.
  /// Bind each UUID to one immutable text revision and attachment list.
  /// A handoff preserves both identities; an edit replaces at least one.
  Future<ChatSendResult> submit() async {
    if (!canSubmit) {
      throw StateError('Draft cannot be submitted while empty or busy');
    }
    final payload = (draft: store.capture(_key), files: _attachments);
    if (_attempt != null && _attempt != payload) {
      _idempotencyKey = _uuidGenerator();
    }
    _attempt = payload;
    final messageId = _idempotencyKey;
    _sending = true;
    _errorMessage = null;
    final pending = PendingSend.toThread(
      apiClient: apiClient,
      profile: profile,
      thread: thread,
      text: payload.draft?.text.trim() ?? '',
      source: _source,
      attachments: [for (final attachment in payload.files) attachment.blob],
      idempotencyKey: messageId,
    )..addListener(() => onSendStateChanged?.call());
    _pendingSend = pending;

    try {
      final result = await pending.result;
      // Receipts carry an ID, not a body. Only that ID confirms this payload.
      if (result.messageId.toLowerCase() != messageId.toLowerCase()) {
        throw StateError('Receipt does not match the submitted message');
      }
      final confirmed = payload.draft;
      if (confirmed != null) store.clearIfUnchanged(confirmed);
      if (_disposed) return result;
      retarget(result.threadId);
      _resetForNextDraft();
      return result;
    } on BridgeApiException catch (e) {
      _errorMessage = e.message;
      rethrow;
    } on Object {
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

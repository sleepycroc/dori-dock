import 'dart:async';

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
  }) : _uuidGenerator = uuidGenerator ?? generateUuidV4,
       _idempotencyKey = (uuidGenerator ?? generateUuidV4)() {
    unawaited(retarget((profile: profile, thread: thread)));
  }

  final BridgeApiClient apiClient;
  DraftKey? _key;
  String get profile => key.profile;
  String? get thread => key.thread;
  final void Function()? onSendStateChanged;
  final String Function() _uuidGenerator;

  String _idempotencyKey;
  String _source = 'text';
  final List<DraftAttachment> _attachments = <DraftAttachment>[];
  int _nextAttachmentId = 0;
  bool _sending = false;
  bool _disposed = false;
  PendingSend? _pendingSend;
  bool _uploading = false;
  String? _errorMessage;

  String get idempotencyKey => _idempotencyKey;
  String get text => store.read(key);
  DraftKey get key => _key!;
  DraftStore get store => apiClient.settingsStore.drafts;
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

  void _setText(String value) => unawaited(store.write(key, value));

  void updateTextFromKeyboard(String next) {
    if (next == text) return;
    _setText(next);
    if (next.trim().isEmpty && _attachments.isEmpty) {
      _source = 'text';
    }
    _errorMessage = null;
  }

  void setDictatedText(String dictated) {
    final trimmed = dictated.trim();
    if (trimmed.isEmpty) return;
    _setText(text.trim().isEmpty ? trimmed : '${text.trimRight()} $trimmed');
    _source = 'voice';
    _errorMessage = null;
  }

  void addUploadedBlob(BlobMetadata blob) {
    _attachments.add(DraftAttachment(_nextAttachmentId++, blob));
    _errorMessage = null;
  }

  void removeAttachment(int id) {
    _attachments.removeWhere((attachment) => attachment.id == id);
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

  Future<void> retarget(DraftKey next) {
    final previous = _key;
    _key = next;
    // A fresh composer restores its destination, never another profile's text.
    if (previous == null || previous.profile != next.profile) {
      return Future.value();
    }
    return store.moveIfUnchanged(previous, next, store.read(previous));
  }

  /// Sends the current draft, waiting out connection failures. Reuses the same
  /// [idempotencyKey] when the owner sends again after another error, rotating
  /// it only after a success or explicit discard.
  Future<ChatSendResult> submit() async {
    if (!canSubmit) {
      throw StateError('Draft cannot be submitted while empty or busy');
    }
    final snapshot = store.capture(key);
    _sending = true;
    _errorMessage = null;
    final pending = PendingSend.toThread(
      apiClient: apiClient,
      profile: profile,
      thread: snapshot.key.thread,
      text: snapshot.text,
      source: _source,
      attachments: [for (final attachment in _attachments) attachment.blob],
      idempotencyKey: _idempotencyKey,
    )..addListener(() => onSendStateChanged?.call());
    _pendingSend = pending;

    try {
      final result = await pending.result;
      store.clearSubmittedIfUnchanged(snapshot, _disposed ? null : key);
      if (_disposed) return result;
      unawaited(retarget((profile: profile, thread: result.threadId)));
      _resetForNextDraft();
      return result;
    } on BridgeApiException catch (e) {
      _errorMessage = e.message;
      rethrow;
    } on Object {
      _errorMessage = 'Message not sent.';
      rethrow;
    } finally {
      store.release(snapshot);
      _sending = false;
      _pendingSend = null;
    }
  }

  void discard() {
    _setText('');
    _resetForNextDraft();
  }

  void _resetForNextDraft() {
    _source = 'text';
    _attachments.clear();
    _errorMessage = null;
    _idempotencyKey = _uuidGenerator();
  }
}

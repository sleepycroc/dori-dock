part of 'draft_store.dart';

/// The destination of the request never changes. Its draft can move to a
/// different conversation while the receiver is processing that request.
class DraftSend {
  DraftSend({
    required this.target,
    required this.messageId,
    required this.pairingId,
    required this.source,
    required this.draft,
    required this.files,
  });

  final DraftKey target;
  final String messageId;
  final String pairingId;
  final String source;
  final DraftSnapshot? draft;
  final List<BlobMetadata> files;
  String get text => draft?.text ?? '';

  bool matches(String body, List<BlobMetadata> attachments) {
    if (text != body || files.length != attachments.length) return false;
    for (final (index, file) in files.indexed) {
      final other = attachments[index];
      if (file.sha256 != other.sha256 || file.name != other.name) return false;
    }
    return true;
  }

  Map<String, Object?> _encode(Map<String, DraftSnapshot> entries) {
    final location = draft?._location;
    return {
      'profile': target.profile,
      'thread': target.thread,
      'messageId': messageId,
      'pairingId': pairingId,
      'source': source,
      'text': text,
      'attachments': [for (final file in files) file.toJson()],
      if (location != null && entries[location] == draft) 'owner': location,
    };
  }

  factory DraftSend._decode(
    Map<String, dynamic> json,
    Map<String, DraftSnapshot> entries,
  ) {
    final owner = entries[json['owner']];
    final text = json['text'] as String;
    return DraftSend(
      target: (
        profile: json['profile'] as String,
        thread: json['thread'] as String?,
      ),
      messageId: json['messageId'] as String,
      pairingId: json['pairingId'] as String,
      source: json['source'] as String,
      // A detached send must not acquire a newer, even identical, edit.
      draft: text.isEmpty
          ? null
          : owner?.text == text
          ? owner
          : DraftSnapshot._('', text),
      files: [
        for (final file in json['attachments'] as List)
          BlobMetadata.fromJson(file as Map<String, dynamic>),
      ],
    );
  }
}

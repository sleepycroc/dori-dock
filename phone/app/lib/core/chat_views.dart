class ChatView {
  const ChatView({
    required this.id,
    required this.name,
    required this.builtin,
    required this.groups,
  });

  final String id;
  final String name;
  final bool builtin;
  final List<ChatViewGroup> groups;

  factory ChatView.fromJson(Map<String, dynamic> json) => ChatView(
    id: json['id'] as String,
    name: json['name'] as String,
    builtin: json['builtin'] as bool,
    groups: List<ChatViewGroup>.unmodifiable(
      (json['groups'] as List<dynamic>).map(
        (item) => ChatViewGroup.fromJson(item as Map<String, dynamic>),
      ),
    ),
  );
}

class ChatViewGroup {
  const ChatViewGroup({
    required this.id,
    required this.title,
    required this.threadIds,
  });

  final String id;
  final String? title;
  final List<String> threadIds;

  factory ChatViewGroup.fromJson(Map<String, dynamic> json) => ChatViewGroup(
    id: json['id'] as String,
    title: json['title'] as String?,
    threadIds: List<String>.unmodifiable(json['threadIds'] as List<dynamic>),
  );
}

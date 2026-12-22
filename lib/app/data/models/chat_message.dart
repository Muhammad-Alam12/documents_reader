enum ChatRole { user, model }

class ChatMessage {
  final ChatRole role;
  final String text;
  final DateTime at;
  final bool isError;
  ChatMessage({
    required this.role,
    required this.text,
    DateTime? at,
    this.isError = false,
  }) : at = at ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'role': role.name,
    'text': text,
    'at': at.toIso8601String(),
    'isError': isError,
  };
  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
    role: ChatRole.values.byName(j['role']),
    text: j['text'],
    at: DateTime.parse(j['at']),
    isError: j['isError'] ?? false,
  );
}

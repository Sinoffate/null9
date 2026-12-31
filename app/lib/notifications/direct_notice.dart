import 'package:flutter/foundation.dart';

/// What a notification says about a private conversation. It has nothing of what was
/// written, because only the open app can read that.
@immutable
class DirectNotice {
  const DirectNotice({
    required this.chatId,
    required this.number,
    required this.author,
    required this.isGroup,
    required this.isRequest,
  });

  final String chatId;

  /// Of the newest message.
  final int number;

  /// The name of whoever wrote it. Not used for a request.
  final String author;
  final bool isGroup;

  /// Whether the person has not accepted the conversation yet.
  final bool isRequest;
}

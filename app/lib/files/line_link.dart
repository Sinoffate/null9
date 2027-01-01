import 'package:flutter/widgets.dart';

/// Leads to a line of a text file that someone shared. Only people who can see its message
/// can follow it.
@immutable
class LineLink {
  const LineLink({
    required this.server,
    this.chatId,
    required this.messageId,
    required this.fileId,
    required this.line,
  });

  /// Null for anything that is not exactly such a link.
  static LineLink? parse(String text) {
    final match = _whole.firstMatch(text);
    return match == null
        ? null
        : LineLink(
            server: match[1]!,
            chatId: match[2],
            messageId: match[3]!,
            fileId: match[4]!,
            line: int.parse(match[5]!),
          );
  }

  static const _id = '[A-Za-z0-9_-]{1,64}';

  /// What one looks like within other text.
  static const pattern =
      'null9://([A-Za-z0-9.:[\\]-]{1,260})/(?:message|chat/($_id))'
      '/($_id)/($_id)#L([1-9][0-9]{0,6})(?![A-Za-z0-9_-])';
  static final _whole = RegExp('^$pattern\$');

  /// The host and port of the server that has the file.
  final String server;

  /// The private conversation with the message. Null for a channel.
  final String? chatId;
  final String messageId;
  final String fileId;

  /// Counted from 1.
  final int line;

  /// To another line of the same file.
  LineLink at(int line) => LineLink(
    server: server,
    chatId: chatId,
    messageId: messageId,
    fileId: fileId,
    line: line,
  );

  @override
  bool operator ==(Object other) => other is LineLink && '$other' == '$this';

  @override
  int get hashCode => '$this'.hashCode;

  @override
  String toString() {
    final place = chatId == null ? 'message' : 'chat/$chatId';
    return 'null9://$server/$place/$messageId/$fileId#L$line';
  }
}

/// A number as people write it.
String countText(int count) =>
    '$count'.replaceAllMapped(RegExp(r'\B(?=(?:\d{3})+$)'), (_) => ',');

String lineText(int line) => 'Line ${countText(line)}';

/// Lets the messages below it open links to lines. Without it they stay text.
class LineLinks extends InheritedWidget {
  const LineLinks({super.key, required this.open, required super.child});

  /// Null while there are none.
  final void Function(LineLink link)? open;

  static void Function(LineLink link)? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LineLinks>()?.open;

  @override
  bool updateShouldNotify(LineLinks old) => old.open != open;
}

import '../../ai/models.dart';
import '../../api/models.dart';
import '../../files/file_list.dart' show mayBePicture;
import '../../message_body/markup.dart';

/// The most letters in a headline.
const longestHeadline = 90;

/// The newest message that a headline can quote, or null.
Message? newestIn(List<Message> messages) => messages.reversed
    .where(
      (message) =>
          !message.isDeleted &&
          !message.isSavedCopy &&
          // Nobody says what the server writes about people's days.
          message.kind != MessageKind.celebration &&
          // A headline has the name of whoever said it.
          message.kind.isPost &&
          headlineOf(message, _asIs) != '',
    )
    .firstOrNull;

String _asIs(String id) => id;

/// The words of [message] exactly as its author wrote them, without the signs that format
/// them. A long one ends with "…" after a whole word. It adds nothing, not even for a
/// message that has only a file: that one is quoted by the name of the file.
/// [timeInWords] is for the times in it. Without that, they stay in UTC.
String headlineOf(
  Message message,
  String Function(String id) nameOf, {
  String Function(DateTime moment)? timeInWords,
}) {
  final words = message.news != null
      // A stranger wrote it, so none of it means anything.
      ? message.words
      : message.words.trim().isEmpty
      ? message.files.map((file) => file.name).join(', ')
      : _wordsOf(
          parseMessage(message.words, hasMoments: timeInWords != null),
          nameOf,
          timeInWords,
        );
  final line = words.replaceAll(RegExp(r'\s+'), ' ').trim();
  final letters = line.runes.toList();
  if (letters.length <= longestHeadline) return line;
  final start = String.fromCharCodes(letters.take(longestHeadline));
  final end = start.lastIndexOf(' ');
  // Some languages write without spaces.
  return '${start.substring(0, end > longestHeadline ~/ 2 ? end : start.length)}…';
}

String _wordsOf(
  List<MessageBlock> blocks,
  String Function(String id) nameOf,
  String Function(DateTime moment)? timeInWords,
) => [
  for (final block in blocks)
    switch (block) {
      ParagraphBlock(:final runs) => [
        for (final run in runs)
          if (run.mention)
            '@${nameOf(run.text)}'
          else if (run.moment case final moment?)
            timeInWords!(moment)
          else
            run.text,
      ].join(),
      CodeBlock(:final code) => code,
      QuoteBlock(:final blocks) => _wordsOf(blocks, nameOf, timeInWords),
      ListBlock(:final items) => [
        for (final item in items) _wordsOf(item.blocks, nameOf, timeInWords),
      ].join(' '),
    },
].join(' ');

/// The newest picture among the last messages, with the message that it came with.
({Message message, SharedFile file})? pictureIn(List<Message> messages) {
  for (final message in messages.reversed.take(30)) {
    if (message.isDeleted) continue;
    for (final file in message.files) {
      if (mayBePicture(file)) return (message: message, file: file);
    }
  }
  return null;
}

import 'package:flutter/widgets.dart' show StringCharacters;

import '../message_body/markup.dart';

/// About 15 seconds of speech.
const _longest = 200;

/// Code stays as it is, because these marks mean nothing in it.
final _codeOrHidden = RegExp(r'```[\s\S]*?```|`[^`\n]+`|\|\|[\s\S]+?\|\|');
final _emojiName = RegExp(r'(?<!\w):(?=\w*[A-Za-z])(\w{2,32}):');
final _spaces = RegExp(r'\s+');

/// Not only dots and the like.
final _hasWords = RegExp(r'[^\p{P}\p{Z}]', unicode: true);
final _hasEnd = RegExp(r'[.!?…,;:]$');

/// What a voice says for the text of a message: without marks, and with a word in place of
/// code, addresses and what the writer hid. [nameOf] gives the name behind a mention.
///
/// Empty if there is nothing to say.
String spokenText(String body, String? Function(String userId) nameOf) {
  final shown = body.replaceAllMapped(
    _codeOrHidden,
    (match) => match[0]!.startsWith('|') ? ' spoiler ' : match[0]!,
  );
  return _shorten(_calm(_blocks(parseMessage(shown), nameOf)));
}

/// Text from a stranger, in which no sign means anything.
String spokenPlain(String text) => _shorten(_calm(text));

/// A name that someone chose, for a voice.
String spokenName(String name) => _shorten(_calm(name), 40);

String _blocks(
  List<MessageBlock> blocks,
  String? Function(String userId) nameOf,
) {
  final parts = [
    for (final block in blocks)
      switch (block) {
        ParagraphBlock(:final runs) => _runs(runs, nameOf),
        CodeBlock() => 'code',
        QuoteBlock(:final blocks) => _blocks(blocks, nameOf),
        ListBlock(:final items) => _join([
          for (final item in items) _blocks(item.blocks, nameOf),
        ]),
      },
  ];
  return _join(parts);
}

/// With a pause between the parts.
String _join(List<String> parts) {
  final all = StringBuffer();
  for (final part in parts.map((part) => part.trim())) {
    if (part.isEmpty) continue;
    if (all.isNotEmpty) all.write(_hasEnd.hasMatch('$all') ? ' ' : '. ');
    all.write(part);
  }
  return '$all';
}

String _runs(List<TextRun> runs, String? Function(String userId) nameOf) {
  final all = StringBuffer();
  MessageLink? last;
  for (final run in runs) {
    final link = run.link;
    if (link != null && link.showsAddress) {
      // The parts of one address share it.
      if (!identical(link, last)) all.write(' link ');
    } else if (run.code) {
      all.write(' code ');
    } else if (run.mention) {
      all.write(nameOf(run.text) ?? 'someone');
    } else {
      all.write(
        run.text.replaceAllMapped(
          _emojiName,
          (match) => ' ${match[1]!.replaceAll('_', ' ')} ',
        ),
      );
    }
    last = link;
  }
  return '$all';
}

/// One line, without long rows of the same character.
String _calm(String text) {
  final calm = StringBuffer();
  String? last;
  var times = 0;
  for (final character in withoutHiddenControls(
    text,
  ).replaceAll(_spaces, ' ').trim().characters) {
    times = character == last ? times + 1 : 1;
    last = character;
    if (times <= 3) calm.write(character);
  }
  final result = '$calm';
  return _hasWords.hasMatch(result) ? result : '';
}

String _shorten(String text, [int longest = _longest]) {
  final characters = text.characters;
  if (characters.length <= longest) return text;
  final start = '${characters.take(longest)}';
  final space = start.lastIndexOf(' ');
  return '${space > longest ~/ 2 ? start.substring(0, space) : start}…';
}

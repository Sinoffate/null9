import 'dart:math';

import 'package:flutter/painting.dart' show TextRange;

/// Where the spoilers in a message are, with the bars around them. Bars in code count for
/// nothing, but code between bars is covered.
///
/// The server finds them in the same way, in `server/src/spoilers.rs`.
List<TextRange> spoilersIn(String text) {
  if (!text.contains('||')) return const [];
  final found = <TextRange>[];
  int? open;
  final deadEnds = <int, int>{};
  var at = 0;
  while (at < text.length) {
    switch (text[at]) {
      case r'\' when text.startsWith(_punctuation, at + 1):
        at += 2;
      case '`' || '~':
        at = _afterCode(text, at, deadEnds);
      case '|' when text.startsWith('|', at + 1):
        if (open != null && text.substring(open + 2, at).trim().isNotEmpty) {
          found.add(TextRange(start: open, end: at + 2));
          open = null;
        } else {
          open = at;
        }
        at += 2;
      default:
        at++;
    }
  }
  return found;
}

final _punctuation = RegExp(r'[!-/:-@\[-`{-~]');
final _beforeFence = RegExp(r'^[ \t>\-*.)0-9]*$');
final _beforeFenceEnd = RegExp(r'^[ \t>]*');

/// How many of the character at [at] stand there in a row.
int _run(String text, int at) {
  var end = at + 1;
  while (end < text.length && text[end] == text[at]) {
    end++;
  }
  return end - at;
}

/// Where the code ends that starts at [at], or only these signs if none does. [deadEnds]
/// remembers up to where no backticks of a length follow, so that nothing is searched twice.
int _afterCode(String text, int at, Map<int, int> deadEnds) {
  final sign = text[at];
  final length = _run(text, at);
  final inside = at + length;
  int lineEnd(int from) {
    final end = text.indexOf('\n', from);
    return end < 0 ? text.length : end;
  }

  final line = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
  // In a quote or a list too.
  if (length >= 3 &&
      _beforeFence.hasMatch(text.substring(line, at)) &&
      (sign == '~' || !text.substring(inside, lineEnd(inside)).contains('`'))) {
    var end = lineEnd(inside);
    while (end < text.length) {
      final start = end + 1;
      end = lineEnd(start);
      final marks = text
          .substring(start, end)
          .replaceFirst(_beforeFenceEnd, '')
          .trimRight();
      if (marks.length >= length && marks == sign * marks.length) break;
    }
    return min(end + 1, text.length);
  }
  if (sign == '~' || at < (deadEnds[length] ?? 0)) return inside;
  var next = inside;
  while (next < text.length) {
    if (text[next] == '`') {
      final other = _run(text, next);
      next += other;
      if (other == length) return next;
    } else if (text[next] == '\n' &&
        text.substring(next + 1, lineEnd(next + 1)).trim().isEmpty) {
      // Code within a line goes no further than its paragraph.
      break;
    } else {
      next++;
    }
  }
  deadEnds[length] = next;
  return inside;
}

/// [text] in parts, without the bars of its [spoilers].
Iterable<({String words, bool isSpoiler})> partsOf(
  String text,
  List<TextRange> spoilers,
) sync* {
  var done = 0;
  for (final TextRange(:start, :end) in spoilers) {
    if (start > done) {
      yield (words: text.substring(done, start), isSpoiler: false);
    }
    yield (words: text.substring(start + 2, end - 2), isSpoiler: true);
    done = end;
  }
  if (done < text.length || spoilers.isEmpty) {
    yield (words: text.substring(done), isSpoiler: false);
  }
}

/// What stands in place of a spoiler where nobody can open it.
const hiddenSpoiler = '[Spoiler]';

String withoutSpoilers(String text) => [
  for (final (:words, :isSpoiler) in partsOf(text, spoilersIn(text)))
    isSpoiler ? hiddenSpoiler : words,
].join();

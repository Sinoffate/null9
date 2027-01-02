import 'dart:math';

import 'package:flutter/painting.dart' show TextRange;

/// Where the spoilers in a message are, with the bars around them. Bars in code count for
/// nothing, but code between bars is covered.
///
/// The server finds them in the same way, in `server/src/spoilers.rs`.
List<TextRange> spoilersIn(String text) => findSpoilers(text).spoilers;

/// The spoilers in [text], and where a block of code stands right beside their bars. Markdown
/// wants it on lines of its own, so a line has to end there before it reads the text.
({List<TextRange> spoilers, Set<int> lineEnds}) findSpoilers(String text) {
  if (!text.contains('||')) return (spoilers: const [], lineEnds: const {});
  final found = <TextRange>[];
  int? open;
  final deadEnds = _DeadEnds();
  var at = 0;
  while (at < text.length) {
    switch (text[at]) {
      case r'\' when text.startsWith(_punctuation, at + 1):
        at += 2;
      case '`' || '~':
        at = _afterCode(text, at, open, deadEnds);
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
  return (spoilers: found, lineEnds: deadEnds.lineEnds);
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

/// What was searched for in vain, so that nothing is searched twice.
class _DeadEnds {
  /// Up to where no backticks of a length follow.
  final backticks = <int, int>{};

  /// The fewest of a sign that open a block of code that never ends.
  final fences = <String, int>{};

  /// See [findSpoilers].
  final lineEnds = <int>{};
}

/// Where the code ends that starts at [at], or only these signs if none does. [open] is where
/// the bars are that may start a spoiler. Behind them, a block of code can also start right
/// after the bars and end right before the next ones, and one without an end is no code.
/// Otherwise it would show what someone wanted to hide.
int _afterCode(String text, int at, int? open, _DeadEnds deadEnds) {
  final sign = text[at];
  final length = _run(text, at);
  final inside = at + length;
  int lineEnd(int from) {
    final end = text.indexOf('\n', from);
    return end < 0 ? text.length : end;
  }

  final line = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
  // In a quote or a list too.
  final isBeside = open != null && open >= line;
  final before = isBeside
      ? text.substring(line, open) + text.substring(open + 2, at)
      : text.substring(line, at);
  final info = text.substring(inside, lineEnd(inside));
  final neverEnds =
      open != null &&
      (info.contains('||') || length >= (deadEnds.fences[sign] ?? length + 1));
  if (length >= 3 &&
      _beforeFence.hasMatch(before) &&
      (sign == '~' || !info.contains('`'))) {
    if (neverEnds) return inside;
    var end = lineEnd(inside);
    while (end < text.length) {
      final start = end + 1;
      end = lineEnd(start);
      final marks = _beforeFenceEnd
          .matchAsPrefix(text.substring(start, end))!
          .end;
      if (!text.startsWith(sign, start + marks)) continue;
      final many = _run(text, start + marks);
      if (many < length) continue;
      final after = start + marks + many;
      final isEnd = text.substring(after, end).trim().isEmpty;
      if (!isEnd && (open == null || !text.startsWith('||', after))) continue;
      if (isBeside) deadEnds.lineEnds.add(open + 2);
      if (!isEnd) deadEnds.lineEnds.add(after);
      return isEnd ? min(end + 1, text.length) : after;
    }
    if (open == null) return text.length;
    deadEnds.fences[sign] = length;
    return inside;
  }
  if (sign == '~' || at < (deadEnds.backticks[length] ?? 0)) return inside;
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
  deadEnds.backticks[length] = next;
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

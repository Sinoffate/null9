import 'dart:convert';
import 'dart:typed_data';

import '../message_body/markup.dart' show withoutHiddenControls;

/// The most of a text file that is loaded to show it.
const largestShownText = 1000000;

/// Shown in place of a sign that hides or turns the text around it.
const hiddenSign = '\uFFFD';

/// A text file that someone shared, ready to show. The file is untrusted, so nothing in it
/// means anything: it has no links and no formatting.
class SharedText {
  SharedText(this._typed, {required this.isCut})
    : lines = [for (final line in _typed) _shown(line)];

  final List<String> _typed;

  /// As they are on screen, with a mark for each sign that hides or turns text.
  final List<String> lines;

  /// Whether the file goes on after this.
  final bool isCut;

  /// For the clipboard. Without the characters that could press keys in a terminal.
  String get copied => withoutHiddenControls(_typed.join('\n'));
}

/// Reads what is in a file, or its start if [isCut]. Null if it is no text.
SharedText? readSharedText(Uint8List bytes, {required bool isCut}) {
  var text = _decode(bytes);
  if (text.isEmpty || text.contains('\u0000')) return null;
  final ends = RegExp(r'\r\n|\r|\n');
  final lines = text.split(ends);
  if (isCut) {
    if (lines.length > 1) {
      // Half a line.
      lines.removeLast();
    } else if (text.endsWith(hiddenSign)) {
      // Half a letter.
      lines.first = text.substring(0, text.length - 1);
    }
  } else if (lines.length > 1 && lines.last.isEmpty) {
    lines.removeLast();
  }
  return SharedText(lines, isCut: isCut);
}

String _decode(Uint8List bytes) {
  bool startsWith(int first, int second) =>
      bytes.length >= 2 && bytes[0] == first && bytes[1] == second;
  final endian = startsWith(0xFF, 0xFE)
      ? Endian.little
      : startsWith(0xFE, 0xFF)
      ? Endian.big
      : null;
  // This also takes the mark off the start of UTF-8.
  if (endian == null) return utf8.decode(bytes, allowMalformed: true);
  final data = ByteData.sublistView(bytes);
  return String.fromCharCodes([
    for (var at = 2; at + 1 < bytes.length; at += 2) data.getUint16(at, endian),
  ]);
}

/// Everything that a font shows nothing for, and what turns text around.
const _signs =
    r'[\p{Cc}\p{Default_Ignorable_Code_Point}\u2028\u2029\uFFF9-\uFFFB]';

/// A joiner between two emoji and the sign that gives one its color belong to it.
const _ofEmoji =
    r'(?<=[\p{Extended_Pictographic}\p{Emoji_Modifier}\uFE0F])\u200D'
    r'(?=\p{Extended_Pictographic})'
    r'|(?<=\p{Emoji})\uFE0F';
final _hidden = RegExp('$_ofEmoji|($_signs)', unicode: true);

String _shown(String line) {
  if (_isPlain(line)) return line;
  final flat = line.contains('\t') ? _withoutTabs(line) : line;
  return flat.replaceAllMapped(
    _hidden,
    (match) => match[1] == null ? match[0]! : hiddenSign,
  );
}

bool _isPlain(String line) {
  for (var at = 0; at < line.length; at++) {
    final unit = line.codeUnitAt(at);
    if (unit < 0x20 || unit > 0x7E) return false;
  }
  return true;
}

/// Text on screen has no columns, so spaces stand in for them.
String _withoutTabs(String line) {
  const width = 4;
  final out = StringBuffer();
  for (final (at, part) in line.split('\t').indexed) {
    if (at > 0) out.write(' ' * (width - out.length % width));
    out.write(part);
  }
  return '$out';
}

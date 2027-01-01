import 'dart:convert';
import 'dart:typed_data';

import '../message_body/markup.dart' show withoutHiddenControls;
import '../message_body/table_text.dart';

/// The most of a text file that is loaded to show it.
const largestShownText = 1000000;

/// Shown for a sign that hides or turns text once there are too many to name each, and for
/// letters that can't be read.
const hiddenSign = '\uFFFD';

/// Where a line on screen names a sign that hides or turns the text around it.
typedef Mark = ({int start, int end});

/// A text file that someone shared, ready to show. The file is untrusted, so nothing in it
/// means anything: it has no links and no formatting.
class SharedText {
  SharedText(this._typed, {required this.isCut}) {
    final marker = _Marker();
    for (final line in _typed) {
      final (text, marks) = marker.show(line);
      if (marks.isNotEmpty) _marks[lines.length] = marks;
      lines.add(text);
    }
  }

  final List<String> _typed;

  /// As they are on screen, with a mark for each sign that hides or turns text.
  final List<String> lines = [];
  final _marks = <int, List<Mark>>{};

  /// The marks in a line, counted from 0.
  List<Mark> marksIn(int line) => _marks[line] ?? const [];

  /// The first rows if this is a table, up to [most] of them, also as they are on screen. Null
  /// if it is none.
  List<List<String>>? rowsAtStart({required int most}) {
    final marker = _Marker();
    final rows = rowsOfFile(_typed, most: most);
    if (rows == null) return null;
    return [
      for (final row in rows) [for (final cell in row) marker.show(cell).$1],
    ];
  }

  /// Whether the file goes on after this.
  final bool isCut;

  /// For the clipboard. Without the characters that could press keys in a terminal.
  String get copied => withoutHiddenControls(_typed.join('\n'));

  /// The same for one line, counted from 0.
  String copiedLine(int line) => withoutHiddenControls(_typed[line]);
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

/// The second part takes the same sign several times.
final _hidden = RegExp('$_ofEmoji|(($_signs)\\2*)', unicode: true);

const _turning = {
  0x061C, 0x200E, 0x200F, //
  0x202A, 0x202B, 0x202C, 0x202D, 0x202E, //
  0x2066, 0x2067, 0x2068, 0x2069,
};

class _Marker {
  /// A file of nothing but such signs would grow many times over.
  static const _most = 5000;
  int _count = 0;

  (String, List<Mark>) show(String line) {
    if (_isPlain(line)) return (line, const []);
    final flat = line.contains('\t') ? _withoutTabs(line) : line;
    final marks = <Mark>[];
    final out = StringBuffer();
    var at = 0;
    for (final match in _hidden.allMatches(flat)) {
      out.write(flat.substring(at, match.start));
      at = match.end;
      if (match[1] == null) {
        out.write(match[0]);
      } else if (_count == _most) {
        out.write(hiddenSign);
      } else {
        _count++;
        final start = out.length;
        out.write(_name(match[2]!.runes.first, match[1]!.runes.length));
        marks.add((start: start, end: out.length));
      }
    }
    if (at == 0) return (flat, marks);
    out.write(flat.substring(at));
    return ('$out', marks);
  }

  static String _name(int sign, int times) {
    final code = sign.toRadixString(16).toUpperCase().padLeft(4, '0');
    final what = _turning.contains(sign) ? 'turns text' : 'hidden';
    return '[U+$code, $what${times == 1 ? '' : ', $times times'}]';
  }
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

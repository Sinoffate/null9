import 'dart:convert';

import 'package:flutter/services.dart';

import 'file_list.dart' show sizeText;
import 'line_link.dart' show countText;
import 'outgoing_file.dart';

const _mostLines = 25;
const _mostCharacters = 2000;

/// Whether [text] would be a wall of text as a message.
bool isLongPaste(String text) {
  if (text.length > _mostCharacters && text.runes.length > _mostCharacters) {
    return true;
  }
  return _lineCount(text) > _mostLines;
}

int _lineCount(String text) {
  final ends = '\n'.allMatches(text).length;
  return text.endsWith('\n') ? ends : ends + 1;
}

/// How many lines a paste has, in words.
String pasteLines(String text) {
  final count = _lineCount(text);
  return count == 1 ? '1 line' : '${countText(count)} lines';
}

/// How long a paste is, in words. With its [size] if it is too long to count letters.
String aboutPaste(String text, {int? size}) =>
    '${pasteLines(text)}, '
    '${size == null ? '${countText(text.runes.length)} characters' : sizeText(size)}';

final _kinds = {
  'json': RegExp(r'^\s*(?:\{\s*["}]|\[\s*[{"\[\]])'),
  'xml': RegExp(r'^\s*<\?xml\s'),
  'html': RegExp(r'^\s*<(?:!doctype\s+html|html)[\s>]', caseSensitive: false),
  'diff': RegExp(r'^(?:diff --git |--- [^\n]*\n\+\+\+ )'),
  'sh': RegExp(r'^#![^\n]*\b(?:ba|z|da)?sh\b'),
  'py': RegExp(r'^#![^\n]*\bpython'),
};

/// A name for a file with [text], with an ending that fits what it starts like.
String pasteName(String text) {
  for (final MapEntry(key: ending, value: start) in _kinds.entries) {
    if (start.hasMatch(text)) return 'paste.$ending';
  }
  return 'paste.txt';
}

/// [text] as a file to send with a message.
OutgoingFile pastedFile(String text, {String? name}) {
  final bytes = utf8.encode(text);
  return OutgoingFile(
    name: name ?? pasteName(text),
    size: bytes.length,
    open: () => Stream.value(bytes),
    pastedText: text,
  );
}

/// Whether [text] can have a table from a spreadsheet in it. Reading it says more.
bool mayBeTable(String text) => text.contains('\t') && text.contains('\n');

/// Notices text that arrives in a field at once, however it was pasted, and takes it out again
/// if [take] wants it. It looks at long text, or at whatever [looksAt] says.
class LongPasteFormatter extends TextInputFormatter {
  LongPasteFormatter(this.take, {this.looksAt = isLongPaste});

  /// Must also hold for any text that has one in it for which it holds.
  final bool Function(String text) looksAt;

  /// Answers whether it took the text.
  final bool Function(String text) take;

  /// The text before a large part of it went away. "Undo" may bring it back.
  String? _before;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final old = oldValue.text;
    final now = newValue.text;
    if (!looksAt(now)) {
      if (looksAt(old)) _before = old;
      return newValue;
    }
    if (now == old || now == _before) return newValue;
    final (from, to) = _placeOf(oldValue, now);
    final end = now.length - (old.length - to);
    final added = now.substring(from, end);
    if (!looksAt(added) || !take(added)) return newValue;
    return TextEditingValue(
      text: now.replaceRange(from, end, ''),
      selection: TextSelection.collapsed(offset: from),
    );
  }

  /// The part of the old text that something else took the place of.
  static (int, int) _placeOf(TextEditingValue oldValue, String now) {
    final old = oldValue.text;
    final selection = oldValue.selection;
    if (selection.isValid &&
        now.length >= selection.start + old.length - selection.end &&
        now.startsWith(old.substring(0, selection.start)) &&
        now.endsWith(old.substring(selection.end))) {
      return (selection.start, selection.end);
    }
    var from = 0;
    while (from < old.length &&
        from < now.length &&
        old.codeUnitAt(from) == now.codeUnitAt(from)) {
      from++;
    }
    var to = old.length;
    while (to > from &&
        now.length - (old.length - to) > from &&
        old.codeUnitAt(to - 1) ==
            now.codeUnitAt(now.length - old.length + to - 1)) {
      to--;
    }
    return (from, to);
  }
}

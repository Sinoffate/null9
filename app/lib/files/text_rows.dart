import 'dart:math';

import 'package:flutter/widgets.dart' show StringCharacters;

/// Lines of text broken into rows of the same height, so that any line of a long file can be
/// found without laying out those before it.
class TextRows {
  /// [columns] is how many letters of the code font fit beside each other.
  TextRows(this.lines, int columns) {
    final most = max(1, columns);
    for (final (index, line) in lines.indexed) {
      _firstRows.add(_starts.length);
      _add(index, 0);
      _widest = max(_widest, min(most, line.length));
      if (line.length > most || !_isNarrow(line)) _break(index, line, most);
    }
  }

  final List<String> lines;

  /// How many letters fit beside each other in the widest row.
  int get widest => _widest;
  int _widest = 0;

  /// For each row, its line and where in it the row starts.
  final _lines = <int>[];
  final _starts = <int>[];

  /// For each line, its first row.
  final _firstRows = <int>[];

  /// Someone can put any number of marks on one letter.
  static const _longestLetter = 32;

  void _add(int line, int start) {
    _lines.add(line);
    _starts.add(start);
  }

  static bool _isNarrow(String line) {
    for (var at = 0; at < line.length; at++) {
      if (line.codeUnitAt(at) > 0x7E) return false;
    }
    return true;
  }

  void _break(int index, String line, int most) {
    if (_isNarrow(line)) {
      for (var at = most; at < line.length; at += most) {
        _add(index, at);
      }
      return;
    }
    var at = 0;
    var used = 0;
    void put(int length, int width) {
      if (used > 0 && used + width > most) {
        _add(index, at);
        used = 0;
      }
      used += width;
      _widest = max(_widest, used);
      at += length;
    }

    for (final letter in line.characters) {
      if (letter.length > _longestLetter) {
        for (final rune in letter.runes) {
          put(rune > 0xFFFF ? 2 : 1, 1);
        }
      } else {
        // Letters from another font can be twice as wide.
        put(letter.length, letter.codeUnitAt(0) > 0x7E ? 2 : 1);
      }
    }
  }

  int get length => _starts.length;
  int lineOf(int row) => _lines[row];
  int startOf(int row) => _starts[row];
  int endOf(int row) => row + 1 < length && _lines[row + 1] == _lines[row]
      ? _starts[row + 1]
      : lines[_lines[row]].length;
  bool startsLine(int row) => _starts[row] == 0;
  String textOf(int row) =>
      lines[_lines[row]].substring(_starts[row], endOf(row));

  /// The row of a line that has the letter [at].
  int rowOf(int line, {int at = 0}) {
    var low = _firstRows[line];
    var high = line + 1 < lines.length ? _firstRows[line + 1] : length;
    while (high - low > 1) {
      final middle = (low + high) ~/ 2;
      if (_starts[middle] <= at) {
        low = middle;
      } else {
        high = middle;
      }
    }
    return low;
  }
}

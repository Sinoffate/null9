import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../call/keys/terminals.dart';

/// What a terminal shows, put together from its pictures.
class TerminalScreen extends ChangeNotifier {
  /// How many lines that left at the top anyone keeps.
  static const mostLines = 2000;

  int get columns => _columns;
  int _columns = 0;

  /// From the top. Empty before the first whole picture.
  List<List<TerminalRun>> get rows => UnmodifiableListView(_rows);
  List<List<TerminalRun>> _rows = const [];

  /// The last row with anything in it, for a screen reader.
  String get lastRow {
    final last = _rows.lastWhere(
      (row) => row.isNotEmpty,
      orElse: () => const [],
    );
    return last.isEmpty ? 'Empty' : last.map((run) => run.text).join();
  }

  /// Null while it does not show.
  TerminalPlace? get cursor => _cursor;
  TerminalPlace? _cursor;

  /// The lines that left at the top, the oldest first. Null stands for lines that are missing.
  UnmodifiableListView<List<TerminalRun>?> get lines =>
      UnmodifiableListView(_lines);
  final _lines = <List<TerminalRun>?>[];

  /// How many [lines] there ever were. So a view can stay where it is when more come.
  int get lineCount => _lineCount;
  int _lineCount = 0;

  /// Whether a picture is missing. The next whole one comes within seconds.
  bool get isBehind => _needsWhole && _rows.isNotEmpty;

  /// What had to be left out so that a large screen fits.
  TerminalLeft get left => _left;
  TerminalLeft _left = TerminalLeft.nothing;

  bool get isEmpty => _rows.isEmpty;

  int? _number;
  int? _nextLine;
  bool _needsWhole = true;

  /// The next picture may be of another terminal, or one of this one after a while. What is
  /// there stays until it comes.
  void startAnew() {
    _number = null;
    _needsWhole = true;
  }

  /// Forgets everything.
  void clear() {
    startAnew();
    _columns = 0;
    _rows = const [];
    _cursor = null;
    _lines.clear();
    _left = TerminalLeft.nothing;
    _nextLine = null;
    notifyListeners();
  }

  /// Takes in a picture that was checked. One that is older than the last changes nothing.
  void add(TerminalPicture picture) {
    final last = _number;
    if (last != null) {
      final ahead = (picture.number - last) & 0xffffffff;
      if (ahead == 0 || ahead > 0x7fffffff) return;
      // Rows that changed in a picture that is missing would stay as they were.
      if (ahead > 1) _needsWhole = true;
    }
    _number = picture.number;
    _addLines(picture);
    if (picture.isWhole) {
      _needsWhole = false;
      _columns = picture.columns;
      _rows = List.filled(picture.height, const []);
    } else if (picture.columns != _columns || picture.height != _rows.length) {
      _needsWhole = true;
    }
    if (!_needsWhole) {
      for (final row in picture.rows) {
        _rows[row.place] = row.runs;
      }
      _cursor = picture.cursor;
      _left = picture.left;
    }
    notifyListeners();
  }

  void _addLines(TerminalPicture picture) {
    final expected = _nextLine;
    if (expected != null &&
        picture.firstLine != expected &&
        (_lines.isEmpty || _lines.last != null)) {
      _lines.add(null);
      _lineCount++;
    }
    _nextLine = (picture.firstLine + picture.lines.length) & 0xffffffff;
    _lines.addAll(picture.lines);
    _lineCount += picture.lines.length;
    if (_lines.length > mostLines) {
      _lines.removeRange(0, _lines.length - mostLines);
    }
  }
}

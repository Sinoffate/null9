import 'dart:math';

import 'markup.dart' show withoutHiddenControls;

/// The most that a table in a message holds. The heading does not count as a row.
const mostColumns = 12;
const mostRows = 50;

/// The cells in a line such as `| Name | Points |`. Null if it is not one of a table.
///
/// `||hidden||` is none, so an empty cell at the start needs a space.
List<String>? cellsOf(String line) {
  final text = line.trim();
  if (text.length < 5 || !text.startsWith('|') || text.startsWith('||')) {
    return null;
  }
  final cells = <String>[];
  final cell = StringBuffer();
  var isClosed = false;
  for (var at = 1; at < text.length; at++) {
    final sign = text[at];
    isClosed = sign == '|';
    if (isClosed) {
      cells.add('$cell'.trim());
      cell.clear();
    } else if (sign == r'\' && at + 1 < text.length && text[at + 1] == '|') {
      cell.write('|');
      at++;
    } else {
      cell.write(sign);
    }
  }
  return isClosed && cells.length > 1 ? cells : null;
}

final _dashes = RegExp(r'^:?-{3,}:?$');

/// Whether this is the line below the heading that GitHub asks for.
bool isBelowHeading(List<String> cells) => cells.every(_dashes.hasMatch);

/// [rows] as they travel in a message. The first one is the heading.
String withBars(List<List<String>> rows) => [
  for (final (at, row) in rows.indexed) ...[
    // Or the first row would be taken for it.
    if (at == 1 && isBelowHeading(row)) _line([for (final _ in row) '---']),
    _line(row),
  ],
].join('\n');

/// Backslashes that a message takes for a sign before the next character, and leaves out.
final _lostBackslash = RegExp(r'\\(?=[!-/:-@\[-`{-~])');

String _line(List<String> cells) => [
  '|',
  for (final cell in cells)
    ' ${cell.replaceAll(_lostBackslash, r'\\').replaceAll('|', r'\|')} |',
].join();

final _breaks = RegExp('[\\s\u0085]+');

/// Reads a paste from a spreadsheet or from a table on a web page. Null if it is something
/// else, such as code with tabs in it.
List<List<String>>? pastedRows(String text) {
  if (!text.contains('\t')) return null;
  final rows = separated(text, '\t');
  if (rows == null) return null;
  // Browsers put an empty line above a table, and whoever copies whole columns gets the empty
  // rows around them too.
  bool isEmpty(List<String> row) => row.every((cell) => cell.isEmpty);
  while (rows.isNotEmpty && isEmpty(rows.last)) {
    rows.removeLast();
  }
  final first = rows.indexWhere((row) => !isEmpty(row));
  if (first > 0) rows.removeRange(0, first);
  if (rows.length < 2) return null;
  final width = rows.first.length;
  if (width < 2 || rows.any((row) => row.length != width)) return null;
  // Lines that only start with tabs are indented.
  if (rows.every((row) => row.take(width - 1).every((cell) => cell.isEmpty))) {
    return null;
  }
  return rows;
}

/// Reads the rows of a text that has [separator] between its cells, up to [most] of them. Null
/// if a quoted cell never ends.
List<List<String>>? separated(String text, String separator, {int? most}) {
  final rows = <List<String>>[];
  var row = <String>[];
  var at = 0;
  bool endsAt(int place) =>
      place >= text.length ||
      text[place] == separator ||
      text[place] == '\n' ||
      text[place] == '\r';
  while (at < text.length && rows.length != most) {
    String cell;
    final quoted = text[at] == '"' ? _quoted(text, at) : null;
    if (quoted != null && endsAt(quoted.end)) {
      cell = quoted.cell;
      at = quoted.end;
    } else if (quoted == null && text[at] == '"' && separator != '\t') {
      return null;
    } else {
      final start = at;
      while (!endsAt(at)) {
        at++;
      }
      cell = text.substring(start, at);
    }
    row.add(cell.replaceAll(_breaks, ' ').trim());
    if (at < text.length && text[at] == separator) {
      at++;
      if (at < text.length) continue;
      row.add('');
    } else if (text.startsWith('\r\n', at)) {
      at += 2;
    } else {
      at++;
    }
    rows.add(row);
    row = [];
  }
  return rows;
}

/// A cell in quotes that starts at [at]. Spreadsheets put them around a line break, and write
/// quotes inside twice. Null if it has no end.
({String cell, int end})? _quoted(String text, int at) {
  var from = at + 1;
  while (true) {
    final quote = text.indexOf('"', from);
    if (quote < 0) return null;
    if (!text.startsWith('"', quote + 1)) {
      final cell = text.substring(at + 1, quote).replaceAll('""', '"');
      return (cell: cell, end: quote + 1);
    }
    from = quote + 2;
  }
}

/// [rows] as a file that spreadsheets open. Excel needs the mark at its start to read more than
/// plain letters.
String asCsv(List<List<String>> rows) {
  final special = RegExp('[",\r\n]');
  final text = StringBuffer('\uFEFF');
  for (final row in rows) {
    text
      ..write(
        [
          for (final cell in row)
            cell.contains(special) ? '"${cell.replaceAll('"', '""')}"' : cell,
        ].join(','),
      )
      ..write('\r\n');
  }
  return '$text';
}

/// The rows at the start of a file with a table, whose lines are [lines]. Null if it holds
/// something else, or a table with more columns than a message can show.
List<List<String>>? rowsOfFile(List<String> lines, {required int most}) {
  final start = StringBuffer();
  for (final line in lines.take(most * 4)) {
    // A cell can have line breaks, but nobody reads one this long in a preview.
    if (start.length + line.length > 20000) break;
    start.writeln(line);
  }
  List<List<String>>? widest;
  for (final separator in const [',', ';', '\t']) {
    final rows = separated('$start', separator, most: most);
    if (rows == null || rows.length < min(2, lines.length)) continue;
    final width = rows.first.length;
    if (width < 2 ||
        width > mostColumns ||
        rows.any((row) => row.length != width)) {
      continue;
    }
    if (width > (widest?.first.length ?? 0)) widest = rows;
  }
  return widest;
}

/// Spreadsheets calculate what starts with one of these, and some of them also with the wide
/// signs that are used in Chinese and Japanese text. They may take quotes off first.
final _startsFormula = RegExp(r'''^["'\s]*[=+\-@＝＋－＠]''');

/// [rows] for the clipboard, so that a spreadsheet makes cells of them. A cell of someone else
/// must not calculate or open anything there, so it gets a mark in front where it would.
/// [marked] says how many did.
({String text, int marked}) forSpreadsheet(List<List<String>> rows) {
  var marked = 0;
  String safe(String cell) {
    // One with a tab in it would become two, and nothing would look at the second.
    final text = withoutHiddenControls(cell).replaceAll(_breaks, ' ').trim();
    if (_startsFormula.hasMatch(text) && !isNumber(text)) {
      marked++;
      return "'$text";
    }
    return text.startsWith('"') ? '"${text.replaceAll('"', '""')}"' : text;
  }

  final text = [
    for (final row in rows) [for (final cell in row) safe(cell)].join('\t'),
  ].join('\n');
  return (text: text, marked: marked);
}

/// How a number is written: with a point before its parts, as in 1,280.5, or with a comma, as
/// in 1.280,5.
enum NumberStyle {
  point(r'^[+-]?(?:\d{1,3}(?:,\d{3})+|\d+)?(?:\.\d+)?$', ','),
  comma(r'^[+-]?(?:\d{1,3}(?:\.\d{3})+|\d+)?(?:,\d+)?$', '.');

  const NumberStyle(this._pattern, this._between);

  final String _pattern;
  final String _between;
  static final _patterns = {
    for (final style in values) style: RegExp(style._pattern),
  };

  static final _unit = RegExp(r'^([+-]?)\s*[$€£¥₹]\s*|\s*[%$€£¥₹]$');
  static final _space = RegExp("(?<=\\d)[ \u00A0\u202F'’](?=\\d{3}(?!\\d))");
  static final _digit = RegExp(r'\d');

  /// The number that [cell] is. It may have a currency or a percent sign.
  double? read(String cell) {
    if (cell.length > 40 || !cell.contains(_digit)) return null;
    final bare = cell
        .replaceAll('\u2212', '-')
        .replaceAllMapped(_unit, (match) => match[1] ?? '')
        .replaceAll(_space, '');
    if (!_patterns[this]!.hasMatch(bare)) return null;
    return double.tryParse(
      bare.replaceAll(_between, '').replaceAll(',', '.').replaceAll('+', ''),
    );
  }
}

bool isNumber(String cell) =>
    NumberStyle.values.any((style) => style.read(cell) != null);

/// How the numbers in a column are written. Null if it has anything else, or nothing.
NumberStyle? styleOfNumbers(Iterable<String> cells) {
  final filled = cells.where((cell) => cell.isNotEmpty);
  if (filled.isEmpty) return null;
  return NumberStyle.values
      .where((style) => filled.every((cell) => style.read(cell) != null))
      .firstOrNull;
}

/// The places of [cells], from the lowest to the highest or the other way around. Equal ones
/// stay as they were, and empty ones come last.
List<int> sortedPlaces(List<String> cells, {required bool isDown}) {
  final style = styleOfNumbers(cells);
  final numbers = style == null
      ? null
      : [for (final cell in cells) style.read(cell)];
  final words = numbers != null
      ? null
      : [for (final cell in cells) _partsOf(cell)];
  int compare(int a, int b) {
    if (cells[a].isEmpty || cells[b].isEmpty) {
      return (cells[a].isEmpty ? 1 : 0) - (cells[b].isEmpty ? 1 : 0);
    }
    final order = numbers != null
        ? numbers[a]!.compareTo(numbers[b]!)
        : _compareParts(words![a], words[b]);
    return isDown ? -order : order;
  }

  return List.generate(cells.length, (at) => at)..sort((a, b) {
    final order = compare(a, b);
    return order == 0 ? a - b : order;
  });
}

final _parts = RegExp(r'\d+|\D+');

/// So that "Level 9" comes before "Level 10".
List<String> _partsOf(String cell) => [
  for (final part in _parts.allMatches(cell.toLowerCase())) part[0]!,
];

int _compareParts(List<String> a, List<String> b) {
  bool isDigits(String part) => part.startsWith(NumberStyle._digit);
  for (var at = 0; at < a.length && at < b.length; at++) {
    var (one, other) = (a[at], b[at]);
    if (isDigits(one) && isDigits(other)) {
      one = one.replaceFirst(RegExp('^0+'), '');
      other = other.replaceFirst(RegExp('^0+'), '');
      if (one.length != other.length) return one.length - other.length;
    }
    final order = one.compareTo(other);
    if (order != 0) return order;
  }
  return a.length - b.length;
}

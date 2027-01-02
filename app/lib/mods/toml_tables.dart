/// A table of a TOML file. What stands above the first one is in a table without a name.
typedef TomlTable = ({String name, Map<String, String> values});

/// The tables in [text], with those of their values that are on one level: texts, numbers,
/// true and false. Lists and tables inside of values are left out. That is all that a mod
/// needs to say who it is. Throws a [FormatException].
List<TomlTable> readTomlTables(String text) => _Reader(text).read();

class _Reader {
  _Reader(this._text);

  static final _space = RegExp(r'\s*');
  static final _header = RegExp(r'\[\[?([^\[\]\r\n]+)\]\]?');
  static final _key = RegExp(r'([^=#\r\n]+)=[ \t]*');
  static final _plain = RegExp(r'[^\s#,\]}]+');
  static final _restOfLine = RegExp(r'[ \t]*(#[^\n]*)?(\r?\n|$)');
  static final _escape = RegExp(
    r'\\(u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|\r?\n\s*|[^uU])?',
  );

  final String _text;
  var _place = 0;

  Never _refuse() => throw FormatException('This is no TOML', null, _place);

  String? _take(RegExp what, [int group = 0]) {
    final match = what.matchAsPrefix(_text, _place);
    if (match == null) return null;
    _place = match.end;
    return match[group];
  }

  List<TomlTable> read() {
    final tables = <TomlTable>[(name: '', values: {})];
    while (true) {
      _take(_space);
      if (_place == _text.length) return tables;
      if (_text[_place] == '[') {
        final name = _take(_header, 1) ?? _refuse();
        tables.add((name: _bare(name), values: {}));
      } else if (_text[_place] != '#') {
        final key = _take(_key, 1) ?? _refuse();
        final value = _value();
        if (value != null) tables.last.values[_bare(key)] = value;
      }
      if (_take(_restOfLine) == null) _refuse();
    }
  }

  /// A name can stand in quotes.
  String _bare(String written) {
    final name = written.trim();
    if (name.isEmpty) _refuse();
    final first = name[0];
    return name.length > 1 &&
            (first == '"' || first == "'") &&
            name.endsWith(first)
        ? name.substring(1, name.length - 1)
        : name;
  }

  /// Null for a list or a table.
  String? _value() {
    if (_place == _text.length) _refuse();
    switch (_text[_place]) {
      case '"' || "'":
        return _quoted();
      case '[' || '{':
        _skipNested();
        return null;
      default:
        return _take(_plain) ?? _refuse();
    }
  }

  void _skipNested() {
    var depth = 0;
    do {
      if (_place == _text.length) _refuse();
      switch (_text[_place]) {
        case '"' || "'":
          _quoted();
        case '#':
          final end = _text.indexOf('\n', _place);
          _place = end < 0 ? _text.length : end;
        case final sign:
          if (sign == '[' || sign == '{') depth++;
          if (sign == ']' || sign == '}') depth--;
          _place++;
      }
    } while (depth > 0);
  }

  String _quoted() {
    final quote = _text[_place];
    final isLong = _text.startsWith(quote * 3, _place);
    final mark = isLong ? quote * 3 : quote;
    final start = _place + mark.length;
    var end = start;
    while (!_text.startsWith(mark, end)) {
      if (end >= _text.length || (!isLong && _text[end] == '\n')) _refuse();
      end += quote == '"' && _text[end] == r'\' ? 2 : 1;
    }
    // A long text can end with quotes of its own.
    while (isLong && _text.startsWith(mark, end + 1)) {
      end++;
    }
    _place = end + mark.length;
    final inside = _text.substring(start, end);
    return quote == '"' ? inside.replaceAllMapped(_escape, _sign) : inside;
  }

  String _sign(Match match) {
    final code = match[1] ?? _refuse();
    if (code.length > 1 && (code[0] == 'u' || code[0] == 'U')) {
      final number = int.parse(code.substring(1), radix: 16);
      if (number > 0x10FFFF || (number >= 0xD800 && number <= 0xDFFF)) {
        _refuse();
      }
      return String.fromCharCode(number);
    }
    return switch (code) {
      '"' || r'\' => code,
      'n' || 'r' => '\n',
      't' => '\t',
      // A line break that does not count, or a sign without a meaning here.
      _ => '',
    };
  }
}

enum CodeTokenKind { plain, comment, string, number, keyword, added, removed }

typedef CodeToken = ({String text, CodeTokenKind kind});

/// Splits code into the pieces that get their own colour.
///
/// It reads each character once and knows only comments, strings, numbers and
/// keywords. Fuller highlighters run hundreds of patterns that a message could be
/// written to slow down. For an unknown language, everything is plain.
List<CodeToken> tokenizeCode(String code, String language) {
  final name = language.toLowerCase();
  if (name == 'diff' || name == 'patch') return _diff(code);
  final rules = _languages[name];
  if (rules == null) return [(text: code, kind: CodeTokenKind.plain)];
  return _Tokenizer(code, rules).run();
}

List<CodeToken> _diff(String code) => [
  for (final line in RegExp(r'[^\n]*\n|[^\n]+').allMatches(code))
    (
      text: line[0]!,
      kind: switch (line[0]![0]) {
        '+' => CodeTokenKind.added,
        '-' => CodeTokenKind.removed,
        '@' => CodeTokenKind.keyword,
        _ => CodeTokenKind.plain,
      },
    ),
];

class _Rules {
  _Rules(
    String keywords, {
    this.lineComment = '//',
    this.blockComment = ('/*', '*/'),
    this.quotes = '"\'',
    this.longQuotes = const [],
    this.ignoreCase = false,
  }) : keywords = keywords.split(' ').toSet();

  final Set<String> keywords;
  final String? lineComment;
  final (String, String)? blockComment;
  final String quotes;

  /// Quotes whose text may run over several lines. Longest first.
  final List<String> longQuotes;
  final bool ignoreCase;
}

class _Tokenizer {
  _Tokenizer(this.code, this.rules);

  final String code;
  final _Rules rules;
  final _tokens = <CodeToken>[];
  var _plainStart = 0;
  var _pos = 0;

  static final _word = RegExp(r'[A-Za-z_$][A-Za-z0-9_$]*');
  static final _number = RegExp(r'[0-9][A-Za-z0-9_]*(?:\.[0-9][A-Za-z0-9_]*)?');

  List<CodeToken> run() {
    while (_pos < code.length) {
      final end = _comment() ?? _longString() ?? _string();
      if (end != null) {
        _add(end.$1, end.$2);
        continue;
      }
      final word = _word.matchAsPrefix(code, _pos);
      if (word != null) {
        final text = rules.ignoreCase ? word[0]!.toLowerCase() : word[0]!;
        if (rules.keywords.contains(text)) {
          _add(word.end, CodeTokenKind.keyword);
        } else {
          _pos = word.end;
        }
        continue;
      }
      final number = _number.matchAsPrefix(code, _pos);
      if (number != null) {
        _add(number.end, CodeTokenKind.number);
      } else {
        _pos++;
      }
    }
    _endPlain();
    return _tokens;
  }

  (int, CodeTokenKind)? _comment() {
    final line = rules.lineComment;
    // `#` starts a comment only after a space, as in a shell.
    if (line != null &&
        code.startsWith(line, _pos) &&
        (line != '#' || _pos == 0 || ' \t\n'.contains(code[_pos - 1]))) {
      final end = code.indexOf('\n', _pos);
      return (end < 0 ? code.length : end, CodeTokenKind.comment);
    }
    final block = rules.blockComment;
    if (block != null && code.startsWith(block.$1, _pos)) {
      return (_after(block.$2, _pos + block.$1.length), CodeTokenKind.comment);
    }
    return null;
  }

  (int, CodeTokenKind)? _longString() {
    for (final quote in rules.longQuotes) {
      if (code.startsWith(quote, _pos)) {
        return (_after(quote, _pos + quote.length), CodeTokenKind.string);
      }
    }
    return null;
  }

  /// A string that never ends stops at the end of its line.
  (int, CodeTokenKind)? _string() {
    final quote = code[_pos];
    if (!rules.quotes.contains(quote)) return null;
    var end = _pos + 1;
    while (end < code.length && code[end] != '\n') {
      if (code[end] == quote) return (end + 1, CodeTokenKind.string);
      end += code[end] == r'\' && end + 1 < code.length && code[end + 1] != '\n'
          ? 2
          : 1;
    }
    return (end, CodeTokenKind.string);
  }

  int _after(String ending, int from) {
    final end = code.indexOf(ending, from);
    return end < 0 ? code.length : end + ending.length;
  }

  void _add(int end, CodeTokenKind kind) {
    _endPlain();
    _tokens.add((text: code.substring(_pos, end), kind: kind));
    _pos = end;
    _plainStart = end;
  }

  void _endPlain() {
    if (_plainStart == _pos) return;
    _tokens.add((
      text: code.substring(_plainStart, _pos),
      kind: CodeTokenKind.plain,
    ));
  }
}

final _cLike = _Rules(
  'auto bool break case catch char class const constexpr continue default delete do '
  'double else enum explicit extern false float for friend goto if inline int long '
  'namespace new noexcept nullptr NULL operator override private protected public '
  'return short signed sizeof static struct switch template this throw true try '
  'typedef typename union unsigned using virtual void volatile while',
);
final _csharp = _Rules(
  'abstract as async await base bool break case catch char class const continue '
  'decimal default delegate do double else enum event false finally float for foreach '
  'get if in int interface internal is lock long namespace new null object out '
  'override params private protected public readonly record ref return sealed set '
  'short static string struct switch this throw true try typeof uint using var '
  'virtual void while yield',
);
final _dart = _Rules(
  'abstract as assert async await base bool break case catch class const continue '
  'default do double dynamic else enum export extends extension external factory false '
  'final finally for get if implements import in int interface is late library mixin '
  'new null on operator part required rethrow return sealed set static super switch '
  'this throw true try typedef var void when while with yield',
  longQuotes: const ["'''", '"""'],
);
final _go = _Rules(
  'any bool break byte case chan const continue default defer else error fallthrough '
  'false float32 float64 for func go goto if import int int32 int64 interface map nil '
  'package range return rune select string struct switch true type uint var',
  longQuotes: const ['`'],
);
final _java = _Rules(
  'abstract assert boolean break byte case catch char class const continue default do '
  'double else enum extends false final finally float for if implements import '
  'instanceof int interface long native new null package private protected public '
  'record return sealed short static super switch synchronized this throw throws '
  'transient true try var void volatile while yield',
  longQuotes: const ['"""'],
);
final _javascript = _Rules(
  'abstract any as async await boolean break case catch class const continue debugger '
  'declare default delete do else enum export extends false finally for from function '
  'if implements import in instanceof interface keyof let namespace never new null '
  'number of private protected public readonly return static string super switch this '
  'throw true try type typeof undefined unknown var void while yield',
  longQuotes: const ['`'],
);
final _json = _Rules('true false null', quotes: '"');
final _kotlin = _Rules(
  'abstract as break by catch class companion const continue data do else enum false '
  'final finally for fun if import in inline interface internal is lateinit null '
  'object open override package private protected public return sealed super suspend '
  'this throw true try typealias val var when while',
  longQuotes: const ['"""'],
);
final _lua = _Rules(
  'and break do else elseif end false for function goto if in local nil not or repeat '
  'return then true until while',
  lineComment: '--',
  blockComment: null,
);
final _python = _Rules(
  'and as assert async await break case class continue def del elif else except False '
  'finally for from global if import in is lambda match None nonlocal not or pass '
  'raise return self True try while with yield',
  lineComment: '#',
  blockComment: null,
  longQuotes: const ['"""', "'''"],
);
final _ruby = _Rules(
  'alias and begin break case class def do else elsif end ensure false for if in '
  'module next nil not or redo require rescue retry return self super then true undef '
  'unless until when while yield',
  lineComment: '#',
  blockComment: null,
);
// A single quote also starts a lifetime, so it does not start a string.
final _rust = _Rules(
  'as async await bool break const continue crate dyn else enum extern f32 f64 false '
  'fn for i32 i64 if impl in let loop match mod move mut pub ref return self Self '
  'static str struct super trait true type u8 u32 u64 unsafe use usize where while',
  quotes: '"',
);
final _shell = _Rules(
  'case do done elif else esac exit export fi for function if in local return set '
  'shift source then unset until while',
  lineComment: '#',
  blockComment: null,
);
final _sql = _Rules(
  'add all alter and as asc begin between by case check commit constraint create '
  'default delete desc distinct drop else end exists foreign from group having if in '
  'index inner insert into is join key left like limit not null offset on or order '
  'outer primary references returning right rollback select set table then union '
  'unique update values view when where with',
  lineComment: '--',
  ignoreCase: true,
);
final _swift = _Rules(
  'as async await break case catch class continue default defer do else enum extension '
  'false fileprivate final for func guard if import in init inout internal is let nil '
  'open override private protocol public return self static struct super switch throw '
  'throws true try var where while',
  longQuotes: const ['"""'],
);
final _settings = _Rules(
  'true false null yes no on off',
  lineComment: '#',
  blockComment: null,
);

final Map<String, _Rules> _languages = {
  for (final name in const ['c', 'h', 'cpp', 'c++', 'cc', 'hpp']) name: _cLike,
  for (final name in const ['cs', 'csharp', 'c#']) name: _csharp,
  'dart': _dart,
  for (final name in const ['go', 'golang']) name: _go,
  'java': _java,
  for (final name in const [
    'js',
    'jsx',
    'javascript',
    'ts',
    'tsx',
    'typescript',
  ])
    name: _javascript,
  for (final name in const ['json', 'jsonc']) name: _json,
  for (final name in const ['kotlin', 'kt']) name: _kotlin,
  'lua': _lua,
  for (final name in const ['py', 'python']) name: _python,
  for (final name in const ['rb', 'ruby']) name: _ruby,
  for (final name in const ['rs', 'rust']) name: _rust,
  for (final name in const ['bash', 'sh', 'shell', 'zsh', 'console'])
    name: _shell,
  for (final name in const ['sql', 'postgres', 'psql', 'sqlite']) name: _sql,
  'swift': _swift,
  for (final name in const ['ini', 'toml', 'yaml', 'yml', 'conf', 'dockerfile'])
    name: _settings,
};

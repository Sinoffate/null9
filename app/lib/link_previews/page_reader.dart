import 'dart:convert';
import 'dart:typed_data';

/// What a page says about itself. All of it is what a stranger wrote.
typedef PageFacts = ({String title, String description, String? picture});

const maxTitle = 200;
const maxDescription = 300;

/// Reads the start of a page. Runs nothing and loads nothing. Null if the page has no title,
/// or is written in letters that this does not know.
PageFacts? readPage(Uint8List bytes, {String? charset}) {
  final page = _decode(bytes, charset);
  if (page == null) return null;
  final metas = <String, String>{};
  String? title;
  for (final tag in _tags(page)) {
    if (tag.name == 'title') {
      title ??= tag.text;
    } else {
      final name = tag.attributes['property'] ?? tag.attributes['name'];
      final content = tag.attributes['content'];
      if (name != null && content != null && content.trim().isNotEmpty) {
        metas.putIfAbsent(name.trim().toLowerCase(), () => content);
      }
    }
  }
  String find(List<String> names, int max) {
    for (final name in names) {
      final text = plainLine(metas[name] ?? '', max);
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  var called = find(const ['og:title', 'twitter:title'], maxTitle);
  if (called.isEmpty) called = plainLine(_unescape(title ?? ''), maxTitle);
  if (called.isEmpty) return null;
  return (
    title: called,
    description: find(const [
      'og:description',
      'twitter:description',
      'description',
    ], maxDescription),
    picture:
        metas['og:image:secure_url'] ??
        metas['og:image'] ??
        metas['og:image:url'] ??
        metas['twitter:image'],
  );
}

/// [text] as one line without anything that can't be seen, or that changes what stands
/// around it. The server refuses such characters.
String plainLine(String text, int max) {
  final line = text
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_hidden, '')
      .replaceAll(RegExp(' {2,}'), ' ')
      .trim();
  final letters = line.runes;
  return letters.length <= max
      ? line
      : '${String.fromCharCodes(letters.take(max - 1)).trimRight()}…';
}

/// Controls, joiners, unassigned and private characters, and blanks that count as letters.
final _hidden = RegExp(
  r'[\p{C}\p{Zl}\p{Zp}\p{Default_Ignorable_Code_Point}\u2800\uFFFC\uFFFD'
  r'\u{1D159}\u{16FE4}]',
  unicode: true,
);

/// Browsers read these names as Windows' letters for Western Europe.
const _western = {
  'iso-8859-1',
  'latin1',
  'windows-1252',
  'cp1252',
  'us-ascii',
  'ascii',
};

/// What Windows has where the standard has controls.
const _windows = '€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008DŽ\u008F\u0090‘’“”•–—˜™š›œ\u009DžŸ';

String? _decode(Uint8List bytes, String? charset) {
  final start = latin1.decode(
    Uint8List.sublistView(bytes, 0, bytes.length < 1024 ? bytes.length : 1024),
  );
  final name = (charset ?? _charset.firstMatch(start)?[1] ?? 'utf-8')
      .trim()
      .toLowerCase();
  if (name == 'utf-8' || name == 'utf8') {
    return utf8.decode(bytes, allowMalformed: true);
  }
  if (!_western.contains(name)) return null;
  return String.fromCharCodes([
    for (final byte in bytes)
      byte >= 0x80 && byte < 0xA0 ? _windows.codeUnitAt(byte - 0x80) : byte,
  ]);
}

final _charset = RegExp(
  r'''<meta[^>]{0,200}charset\s*=\s*["']?([\w-]{1,40})''',
  caseSensitive: false,
);

typedef _Tag = ({String name, Map<String, String> attributes, String text});

/// The titles and metas before the body of a page. Goes through it once, whatever is in it.
Iterable<_Tag> _tags(String page) sync* {
  final lower = page.toLowerCase();
  // Some letters get longer in small ones, and then the places no longer fit.
  if (lower.length != page.length) return;
  var at = 0;
  while ((at = page.indexOf('<', at)) >= 0) {
    if (page.startsWith('<!--', at)) {
      final end = page.indexOf('-->', at + 4);
      if (end < 0) return;
      at = end + 3;
      continue;
    }
    final name = _name.matchAsPrefix(lower, at + 1)?[0];
    at++;
    if (name == null) continue;
    if (name == 'body') return;
    final attributes = <String, String>{};
    at = _readAttributes(page, at + name.length, attributes);
    if (name == 'meta') {
      yield (name: name, attributes: attributes, text: '');
    } else if (_closed.contains(name)) {
      // Nothing in these is a tag.
      final end = lower.indexOf('</$name', at);
      if (end < 0) return;
      if (name == 'title') {
        yield (
          name: name,
          attributes: attributes,
          text: page.substring(at, end),
        );
      }
      at = end;
    }
  }
}

final _name = RegExp('[a-z][a-z0-9]{0,20}');
const _closed = {
  'title',
  'script',
  'style',
  'noscript',
  'textarea',
  'template',
};

/// Answers with the place after the tag.
int _readAttributes(String page, int at, Map<String, String> into) {
  while (at < page.length) {
    // Blanks and slashes only here, so that nothing goes through a row of them twice.
    if (_between.contains(page[at])) {
      at++;
      continue;
    }
    final start = _attribute.matchAsPrefix(page, at);
    if (start == null) {
      if (page[at] == '>') return at + 1;
      at++;
      continue;
    }
    at = start.end;
    if (start[2] == null) continue;
    if (at >= page.length) break;
    final quote = page[at];
    final int end;
    if (quote == '"' || quote == "'") {
      end = page.indexOf(quote, ++at);
    } else {
      end = page.indexOf(_unquotedEnd, at);
    }
    if (end < 0) return page.length;
    final value = page.substring(at, end);
    into.putIfAbsent(start[1]!.toLowerCase(), () => _unescape(value));
    at = quote == '"' || quote == "'" ? end + 1 : end;
  }
  return page.length;
}

const _between = {' ', '\n', '\t', '\r', '\f', '/'};

/// The name of one, and its equals sign if it has a value.
final _attribute = RegExp(r'''([^\s"'<>/=]{1,60})(\s{0,20}=\s{0,20})?''');
final _unquotedEnd = RegExp(r'[\s>]');

const _entities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'ndash': '–',
  'mdash': '—',
  'hellip': '…',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'laquo': '«',
  'raquo': '»',
  'middot': '·',
  'bull': '•',
  'copy': '©',
  'reg': '®',
  'trade': '™',
  'auml': 'ä',
  'ouml': 'ö',
  'uuml': 'ü',
  'Auml': 'Ä',
  'Ouml': 'Ö',
  'Uuml': 'Ü',
  'szlig': 'ß',
  'eacute': 'é',
  'egrave': 'è',
  'agrave': 'à',
  'ccedil': 'ç',
  'ntilde': 'ñ',
};

final _entity = RegExp(
  r'&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([a-zA-Z]{2,8}));',
);

String _unescape(String text) => text.replaceAllMapped(_entity, (match) {
  if (match[3] case final name?) return _entities[name] ?? match[0]!;
  final code = match[1] == null
      ? int.parse(match[2]!, radix: 16)
      : int.parse(match[1]!);
  final isLetter =
      code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF);
  return isLetter ? String.fromCharCode(code) : '';
});

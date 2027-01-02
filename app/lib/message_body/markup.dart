import 'dart:math';

import 'package:flutter/widgets.dart' show StringCharacters, TextRange;
import 'package:markdown/markdown.dart' as md;

import '../files/line_link.dart';
import '../times/moment.dart';
import 'spoilers.dart';
import 'web_link.dart';

/// A message split into the parts that the app draws.
sealed class MessageBlock {
  const MessageBlock();
}

class ParagraphBlock extends MessageBlock {
  const ParagraphBlock(this.runs);
  final List<TextRun> runs;
}

class CodeBlock extends MessageBlock {
  const CodeBlock(this.code, this.info, {this.spoiler});
  final String code;

  /// What was typed after the opening fence, usually a language. May be empty.
  final String info;
  final Spoiler? spoiler;
}

/// Something that stays covered until the reader asks to see it. What belongs to one spoiler
/// shares the same object.
class Spoiler {}

class QuoteBlock extends MessageBlock {
  const QuoteBlock(this.blocks);
  final List<MessageBlock> blocks;
}

class ListBlock extends MessageBlock {
  const ListBlock(this.items);
  final List<ListItem> items;
}

class ListItem {
  const ListItem(this.number, this.blocks);

  /// The number as typed, such as `3.` or `3)`. Null for a bullet. People answer
  /// numbered questions, so the app never renumbers a list.
  final String? number;
  final List<MessageBlock> blocks;
}

/// Text in one style.
class TextRun {
  const TextRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.mention = false,
    this.emoji = false,
    this.moment,
    this.link,
    this.spoiler,
  });

  /// For a mention, the person's id. For an emoji of the server, its name between colons, as
  /// typed. For a time, its words in UTC.
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final bool mention;
  final bool emoji;

  /// The time that this is, which each reader sees in their own time zone.
  final DateTime? moment;

  /// Runs of one link share the same object.
  final MessageLink? link;
  final Spoiler? spoiler;
}

class MessageLink {
  MessageLink(this.uri, {required this.showsAddress});
  final Uri uri;

  /// Whether the link's text is its address, or there is no address to show. If not, the app must show the address.
  final bool showsAddress;
}

/// The links in a text, in order, each with the words that stand for it, and whether any of
/// them is a spoiler.
List<({MessageLink link, String text, bool isHidden})> linksIn(
  List<MessageBlock> blocks,
) {
  final found = <MessageLink, StringBuffer>{};
  final hidden = <MessageLink>{};
  void read(List<MessageBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case ParagraphBlock(:final runs):
          for (final TextRun(:link, :text, :spoiler) in runs) {
            if (link == null) continue;
            (found[link] ??= StringBuffer()).write(text);
            if (spoiler != null) hidden.add(link);
          }
        case QuoteBlock(:final blocks):
          read(blocks);
        case ListBlock(:final items):
          for (final item in items) {
            read(item.blocks);
          }
        case CodeBlock():
          break;
      }
    }
  }

  read(blocks);
  return [
    for (final MapEntry(key: link, value: text) in found.entries)
      (link: link, text: '$text', isHidden: hidden.contains(link)),
  ];
}

/// The server allows no longer message, so this only guards against a faulty one.
const _maxLength = 16000;

/// Drawing slows down with the number of blocks and runs. Nobody writes a message
/// this fragmented by hand.
const _maxBlocks = 600;
const _maxRuns = 2000;

const _maxDepth = 8;

/// Each has a cover of its own, which takes longer to draw than a run.
const _maxSpoilers = 300;

/// A line that opens more than 20 quotes or lists at once.
final _absurdNesting = RegExp(
  r'^(?:[ \t]*(?:>|[-*](?=[ \t])|\d{1,4}[.)](?=[ \t]))){21}',
  multiLine: true,
);

/// Reads the formatting in a message. A message built to be slow to draw comes back
/// as plain text, and as one spoiler if it has too many.
///
/// Where Markdown would change or hide what someone typed, this follows the typed
/// text instead.
///
/// Headings, tables, HTML, images and link definitions are not formatting here and
/// stay as typed.
///
/// [emoji] has the names of the server's emoji that count, in small letters. [hasLineLinks]
/// says whether a [LineLink] can be pressed. Without [hasMoments], a time is only its words
/// in UTC. Without [hasSpoilers], the bars of a spoiler are only text.
List<MessageBlock> parseMessage(
  String text, {
  Set<String> emoji = const {},
  bool hasLineLinks = false,
  bool hasMoments = false,
  bool hasSpoilers = false,
}) {
  if (hasSpoilers) text = text.replaceAll(_barMark, '');
  final (:spoilers, :lineEnds) = hasSpoilers
      ? findSpoilers(text)
      : (spoilers: const <TextRange>[], lineEnds: const <int>{});
  if (spoilers.length > _maxSpoilers) {
    final words = [for (final part in partsOf(text, spoilers)) part.words];
    return [
      ParagraphBlock([
        TextRun(withoutHiddenControls(words.join()), spoiler: Spoiler()),
      ]),
    ];
  }
  if (text.length <= _maxLength && !_absurdNesting.hasMatch(text)) {
    final document = md.Document(
      blockSyntaxes: const [
        md.EmptyBlockSyntax(),
        md.FencedCodeBlockSyntax(),
        _QuoteSyntax(),
        _ListSyntax(),
        md.ParagraphSyntax(),
      ],
      inlineSyntaxes: [
        _AsTypedSyntax(),
        if (hasMoments) _MomentSyntax(),
        md.EscapeSyntax(),
        md.CodeSyntax(),
        _MentionSyntax(),
        if (emoji.isNotEmpty) _EmojiSyntax(emoji),
        if (hasLineLinks) _LineLinkSyntax(),
        _BareLinkSyntax(),
        md.EmphasisSyntax.asterisk(),
        md.EmphasisSyntax.underscore(),
        _LabelledLinkSyntax(),
      ],
      withDefaultBlockSyntaxes: false,
      withDefaultInlineSyntaxes: false,
      encodeHtml: false,
    );
    final reader = _Reader();
    final blocks = reader.blocks(
      document.parse(
        spoilers.isEmpty ? text : _withBars(text, spoilers, lineEnds),
      ),
      0,
    );
    if (!reader.tooDeep &&
        reader.blockCount <= _maxBlocks &&
        reader.runCount <= _maxRuns) {
      return blocks;
    }
  }
  return [
    ParagraphBlock([
      for (final (:words, :isSpoiler) in partsOf(text, spoilers))
        TextRun(
          withoutHiddenControls(words),
          spoiler: isSpoiler ? Spoiler() : null,
        ),
    ]),
  ];
}

/// Stand for the bars around a spoiler while a message is read. Markdown takes them for
/// punctuation, as it does the bars.
final _barMark = RegExp('[\u0002\u0003]');
const _start = '|\u0002|', _end = '|\u0003|';

/// [lineEnds] is as in [findSpoilers].
String _withBars(String text, List<TextRange> spoilers, Set<int> lineEnds) {
  /// A new line at [at], in the same quote or list.
  String lineAt(int at) {
    if (!lineEnds.contains(at)) return '';
    final line = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
    final marks = _lineStart.matchAsPrefix(text.substring(line, at))![0]!;
    return '\n${marks.replaceAll(RegExp(r'[^\s>]'), ' ')}';
  }

  final all = StringBuffer();
  var done = 0;
  for (final TextRange(:start, :end) in spoilers) {
    all
      ..write(text.substring(done, start))
      ..write('$_start${lineAt(start + 2)}')
      ..write(text.substring(start + 2, end - 2))
      ..write('${lineAt(end - 2)}$_end');
    done = end;
    // The line that starts there needs no space before it.
    if (lineEnds.contains(end - 2)) {
      while (text.startsWith(' ', done)) {
        done++;
      }
    }
  }
  all.write(text.substring(done));
  return '$all';
}

final _lineStart = RegExp(r'[ \t>\-*.)0-9]*');

final _bars = RegExp(r'\|[\x02\x03]\|');

final _hiddenControls = RegExp(
  '[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u202A-\u202E\u2066-\u2069]',
);

/// Removes characters that can reorder the text around them, such as making an
/// address read backwards. Arabic and Hebrew read correctly without them.
String withoutHiddenControls(String text) =>
    text.replaceAll(_hiddenControls, '');

/// Code shows these characters instead, because they can hide what the code does.
String withVisibleControls(String code) =>
    code.replaceAll(_hiddenControls, '\uFFFD');

class _Reader {
  int blockCount = 0;
  int runCount = 0;
  bool tooDeep = false;

  /// What the text is in at this place. It can go on over several blocks.
  Spoiler? _spoiler;

  List<MessageBlock> blocks(List<md.Node> nodes, int depth) {
    if (depth > _maxDepth) {
      tooDeep = true;
      return const [];
    }
    final result = <MessageBlock>[];
    for (final node in nodes.cast<md.Element>()) {
      blockCount++;
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'p':
          final paragraph = _paragraph(children);
          if (paragraph != null) result.add(paragraph);
        case 'pre':
          result.add(_code(node));
        case 'blockquote':
          result.add(QuoteBlock(blocks(children, depth + 1)));
        case 'list':
          result.add(
            ListBlock([
              for (final item in children.cast<md.Element>())
                ListItem(
                  item.attributes['number'],
                  blocks(item.children!, depth + 1),
                ),
            ]),
          );
      }
    }
    return result;
  }

  CodeBlock _code(md.Element pre) {
    final code = pre.children!.single as md.Element;
    final text = withoutMomentMarks(_asTyped(code.textContent));
    final language = (code.attributes['class'] ?? '').replaceFirst(
      'language-',
      '',
    );
    final rest = pre.attributes['data-metadata'];
    return CodeBlock(
      withVisibleControls(
        text.endsWith('\n') ? text.substring(0, text.length - 1) : text,
      ),
      withVisibleControls(
        _asTyped(rest == null ? language : '$language $rest'),
      ),
      spoiler: _spoiler,
    );
  }

  ParagraphBlock? _paragraph(List<md.Node> nodes) {
    final runs = <TextRun>[];
    _addRuns(runs, nodes, const TextRun(''));
    runCount += runs.length;
    return runs.isEmpty ? null : ParagraphBlock(runs);
  }

  // The parser stops nesting inline formatting at 128 levels.
  void _addRuns(List<TextRun> runs, List<md.Node> nodes, TextRun style) {
    for (final node in nodes) {
      if (node is! md.Element) {
        _addText(runs, node.textContent, style);
        continue;
      }
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'strong':
          _addRuns(runs, children, _styled(style, bold: true));
        case 'em':
          _addRuns(runs, children, _styled(style, italic: true));
        case 'code':
          final code = withVisibleControls(
            withoutMomentMarks(_asTyped(node.textContent)),
          );
          runs.add(_styled(style, text: code, code: true));
        case 'mention':
          runs.add(_styled(style, text: node.textContent, mention: true));
        // Within a link, neither a time nor a picture could be pressed.
        case 'moment' when style.link == null:
          final words = node.textContent;
          runs.add(_styled(style, text: words, moment: readMoment(words)));
        case 'emoji' when style.link == null:
          runs.add(_styled(style, text: node.textContent, emoji: true));
        case 'line' when style.link == null:
          final link = LineLink.parse(node.textContent)!;
          runs.add(
            _styled(
              style,
              text: '${lineText(link.line)} of a file',
              link: MessageLink(Uri.parse('$link'), showsAddress: true),
            ),
          );
        case 'a' when style.link == null:
          final uri = Uri.parse(node.attributes['href']!);
          final shown = node.textContent;
          if (withoutHiddenControls(shown).trim().isEmpty) {
            final link = MessageLink(uri, showsAddress: true);
            runs.add(_styled(style, text: '$uri', link: link));
            continue;
          }
          final link = MessageLink(uri, showsAddress: _sameAddress(shown, uri));
          _addRuns(runs, children, _styled(style, link: link));
        default:
          _addRuns(runs, children, style);
      }
    }
  }

  /// Bars that turned out to be part of code. If a spoiler starts there after all, it covers
  /// that code and what comes after.
  String _asTyped(String text) => text.replaceAllMapped(_bars, (bars) {
    if (bars[0] == _start) _spoiler = Spoiler();
    return '||';
  });

  void _addText(List<TextRun> runs, String text, TextRun style) {
    text.splitMapJoin(
      _bars,
      onMatch: (bars) {
        _spoiler = bars[0] == _start ? Spoiler() : null;
        return '';
      },
      onNonMatch: (words) {
        final shown = withoutHiddenControls(words);
        if (shown.isNotEmpty) runs.add(_styled(style, text: shown));
        return '';
      },
    );
  }

  static bool _sameAddress(String text, Uri uri) =>
      text == withoutHiddenControls(text) && parseWebLink(text) == uri;

  TextRun _styled(
    TextRun style, {
    String text = '',
    bool bold = false,
    bool italic = false,
    bool code = false,
    bool mention = false,
    bool emoji = false,
    DateTime? moment,
    MessageLink? link,
  }) => TextRun(
    text,
    bold: bold || style.bold,
    italic: italic || style.italic,
    code: code,
    mention: mention,
    emoji: emoji,
    moment: moment,
    link: link ?? style.link,
    spoiler: _spoiler,
  );
}

/// `<@user id>`, as the server writes mentions.
class _MentionSyntax extends md.InlineSyntax {
  _MentionSyntax()
    : super(
        r'<@([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})>',
        startCharacter: 0x3C,
        caseSensitive: false,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('mention', match[1]!.toLowerCase()));
    return true;
  }
}

/// A time between its marks. See [writeMoment].
class _MomentSyntax extends md.InlineSyntax {
  _MomentSyntax() : super(momentPattern.pattern, startCharacter: 0x2068);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    // One that does not exist stays the text that was sent.
    parser.addNode(
      readMoment(match[1]!) == null
          ? md.Text(match[1]!)
          : md.Element.text('moment', match[1]!),
    );
    return true;
  }
}

/// `:name:`, for the names that the server has.
class _EmojiSyntax extends md.InlineSyntax {
  _EmojiSyntax(this._names)
    : super(':([A-Za-z0-9_]{2,32}):', startCharacter: 0x3A);

  final Set<String> _names;

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final at = startMatchPos ?? parser.pos;
    final name = pattern.matchAsPrefix(parser.source, at)?[1];
    return name != null &&
        _names.contains(name.toLowerCase()) &&
        super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('emoji', match[0]!));
    return true;
  }
}

/// Of a single character as people see it: a symbol, or one that a mark after it turns into
/// a picture. A few signs such as © count too, which does no harm.
final _isEmoji = RegExp(r'\p{So}|\uFE0F|\u20E3', unicode: true);

/// Whether a message is up to six emoji and nothing else.
bool isOnlyEmoji(List<MessageBlock> blocks) {
  if (blocks case [ParagraphBlock(:final runs)]) {
    var count = 0;
    for (final run in runs) {
      if (run.emoji) {
        count++;
        continue;
      }
      if (run.code || run.mention || run.moment != null || run.link != null) {
        return false;
      }
      for (final one in run.text.characters) {
        if (one.trim().isEmpty) continue;
        if (!_isEmoji.hasMatch(one)) return false;
        count++;
      }
    }
    return count > 0 && count <= 6;
  }
  return false;
}

/// A quote that ends at the first line without a `>`. Markdown would pull a reply
/// typed right under a quote into the other person's words.
class _QuoteSyntax extends md.BlockquoteSyntax {
  const _QuoteSyntax();

  @override
  List<md.Line> parseChildLines(md.BlockParser parser) {
    final lines = <md.Line>[];
    while (!parser.isDone) {
      final marker = _marker.matchAsPrefix(parser.current.content);
      if (marker == null) break;
      lines.add(md.Line(parser.current.content.substring(marker.end)));
      parser.advance();
    }
    return lines;
  }

  static final _marker = RegExp(r' {0,3}>[ \t]?');
}

/// A list that keeps its typed numbers. A line belongs to an item only when it is
/// indented by a tab or by at least two spaces.
class _ListSyntax extends md.BlockSyntax {
  const _ListSyntax();

  @override
  RegExp get pattern => _item;

  static final _item = RegExp(r'^( {0,3})([-*]|\d{1,4}[.)])[ \t]+(?=\S)');
  static final _divider = RegExp(r'^[ \t]*([-*])(?:[ \t]*\1)*[ \t]*$');
  static final _indent = RegExp(r' *');

  @override
  bool canParse(md.BlockParser parser) => _match(parser.current) != null;

  static RegExpMatch? _match(md.Line line) =>
      _divider.hasMatch(line.content) ? null : _item.firstMatch(line.content);

  static bool _isBullet(RegExpMatch item) => '-*'.contains(item[2]!);

  @override
  md.Node parse(md.BlockParser parser) {
    final bullets = _isBullet(_match(parser.current)!);
    final items = <md.Node>[];
    while (!parser.isDone) {
      final item = _match(parser.current);
      if (item == null || _isBullet(item) != bullets) break;
      final lines = [md.Line(parser.current.content.substring(item.end))];
      parser.advance();
      _takeIndented(parser, lines, item[1]!.length, item.end);
      items.add(
        md.Element(
          'item',
          md.BlockParser(lines, parser.document).parseLines(),
          {if (!bullets) 'number': item[2]!},
        ),
      );

      final blank = _blankLines(parser);
      final next = parser.peek(blank);
      if (next != null && _match(next) != null) _skip(parser, blank);
    }
    return md.Element('list', items);
  }

  /// Moves the indented lines after an item's first line into [lines].
  static void _takeIndented(
    md.BlockParser parser,
    List<md.Line> lines,
    int markerIndent,
    int textIndent,
  ) {
    while (!parser.isDone) {
      final blank = _blankLines(parser);
      final next = parser.peek(blank);
      if (next == null) return;
      final tab = next.content.startsWith('\t');
      final indent = _indent.matchAsPrefix(next.content)!.end;
      if (!tab && indent < markerIndent + 2) return;
      _skip(parser, blank);
      lines.addAll([for (var i = 0; i < blank; i++) md.Line('')]);
      lines.add(
        md.Line(next.content.substring(tab ? 1 : min(indent, textIndent))),
      );
      parser.advance();
    }
  }

  static int _blankLines(md.BlockParser parser) {
    var count = 0;
    while (parser.peek(count)?.isBlankLine ?? false) {
      count++;
    }
    return count;
  }

  static void _skip(md.BlockParser parser, int lines) {
    for (var i = 0; i < lines; i++) {
      parser.advance();
    }
  }
}

/// Common chat text that Markdown would take characters out of: `5*3 and 4*2`, and
/// the shrug.
class _AsTypedSyntax extends md.InlineSyntax {
  _AsTypedSyntax() : super(r'(?<=\d)\*(?=\d)|¯\\_\(ツ\)_/¯');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Text(match[0]!));
    return true;
  }
}

/// A [LineLink] on its own. It never leaves the app, so it shows as words.
class _LineLinkSyntax extends md.InlineSyntax {
  _LineLinkSyntax() : super(LineLink.pattern, startCharacter: 0x6E);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    if (start > 0 &&
        _BareLinkSyntax._wordCharacter.hasMatch(parser.source[start - 1])) {
      return false;
    }
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('line', match[0]!));
    return true;
  }
}

/// A web address on its own. Nothing inside it counts as formatting.
class _BareLinkSyntax extends md.InlineSyntax {
  _BareLinkSyntax()
    : super(
        'https?://(?:$_character|\\[(?:$_character)*\\])+',
        caseSensitive: false,
      );

  // Addresses may hold pairs of square brackets. A single `]` can end a label.
  static const _character =
      r'(?!\|[\x02\x03])[^\s<>\[\]"`“”‘’«»、。，！？；：（）「」『』【】《》]';

  static final _wordCharacter = RegExp(r'[A-Za-z0-9]');

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    if (start > 0 && _wordCharacter.hasMatch(parser.source[start - 1])) {
      return false;
    }
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final address = _withoutSentenceEnd(match[0]!);
    // Half an address would open the wrong page.
    final cutShort = parser.source.startsWith('[', match.end);
    final uri = cutShort ? null : parseWebLink(address);
    parser.addNode(
      uri == null
          ? md.Text(address)
          : md.Element.text('a', address, {'href': uri.toString()}),
    );
    parser.consume(address.length);
    return false;
  }

  /// Leaves out the full stop in "see https://a.example." and the bracket in
  /// "(https://a.example)", but keeps "https://a.example/b_(c)".
  static String _withoutSentenceEnd(String address) {
    var unopened =
        ')'.allMatches(address).length - '('.allMatches(address).length;
    var end = address.length;
    while (true) {
      final last = address[end - 1];
      if (last == ')' && unopened > 0) {
        unopened--;
      } else if (!'.,:;!?*_~\''.contains(last)) {
        return address.substring(0, end);
      }
      end--;
    }
  }
}

/// `[label](address)`. Anything that is not a web link stays as typed. So does a link
/// with a title, because the app has no place to show the title.
class _LabelledLinkSyntax extends md.LinkSyntax {
  late md.InlineParser _parser;
  late int _labelEnd;

  @override
  Iterable<md.Node>? close(
    md.InlineParser parser,
    covariant md.SimpleDelimiter opener,
    md.Delimiter? closer, {
    String? tag,
    required List<md.Node> Function() getChildren,
  }) {
    _parser = parser;
    _labelEnd = parser.pos;
    return super.close(
      parser,
      opener,
      closer,
      tag: tag,
      getChildren: getChildren,
    );
  }

  @override
  md.Node createNode(
    String destination,
    String? title, {
    required List<md.Node> Function() getChildren,
  }) {
    final uri = title == null && !_barMark.hasMatch(destination)
        ? parseWebLink(destination)
        : null;
    if (uri != null) {
      return md.Element('a', getChildren(), {'href': uri.toString()});
    }
    // The parser now stands on the closing `)`.
    final rest = _parser.source.substring(_labelEnd, _parser.pos + 1);
    return md.Element('span', [md.Text('['), ...getChildren(), md.Text(rest)]);
  }
}

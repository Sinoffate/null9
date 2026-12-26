import 'package:markdown/markdown.dart' as md;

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
  const CodeBlock(this.code, this.info);
  final String code;

  /// What was typed after the opening fence, usually a language. May be empty.
  final String info;
}

class QuoteBlock extends MessageBlock {
  const QuoteBlock(this.blocks);
  final List<MessageBlock> blocks;
}

class ListBlock extends MessageBlock {
  const ListBlock(this.items, {this.firstNumber});
  final List<List<MessageBlock>> items;

  /// Null for a list with bullets.
  final int? firstNumber;
}

/// Text in one style.
class TextRun {
  const TextRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.mention = false,
    this.link,
  });

  /// For a mention, the person's id.
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final bool mention;

  /// Runs of one link share the same object.
  final MessageLink? link;
}

class MessageLink {
  MessageLink(this.uri, {required this.showsAddress});
  final Uri uri;

  /// Whether the link's text is its address. If not, the app must show the address.
  final bool showsAddress;
}

/// The server allows no longer message, so this only guards against a faulty one.
const _maxLength = 16000;

/// Drawing slows down with the number of blocks and runs. Nobody writes a message
/// this fragmented by hand.
const _maxBlocks = 400;
const _maxRuns = 2000;

/// Deeper quotes and lists are drawn at this depth.
const _maxDepth = 6;

/// A line that opens more than 20 quotes or lists at once.
final _absurdNesting = RegExp(
  r'^(?:[ \t]*(?:>|[-+*](?=[ \t])|\d{1,9}[.)](?=[ \t]))){21}',
  multiLine: true,
);

/// Reads the formatting in a message. A message built to be slow to draw comes back
/// as plain text.
///
/// Headings, tables, HTML, images and link definitions are not formatting here and
/// stay as typed.
List<MessageBlock> parseMessage(String text) {
  if (text.length <= _maxLength && !_absurdNesting.hasMatch(text)) {
    final document = md.Document(
      blockSyntaxes: const [
        md.EmptyBlockSyntax(),
        md.FencedCodeBlockSyntax(),
        md.BlockquoteSyntax(),
        md.UnorderedListSyntax(),
        md.OrderedListSyntax(),
        md.ParagraphSyntax(),
      ],
      inlineSyntaxes: [
        md.EscapeSyntax(),
        md.CodeSyntax(),
        _MentionSyntax(),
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
    final blocks = reader.blocks(document.parse(text), 0);
    if (reader.blockCount <= _maxBlocks && reader.runCount <= _maxRuns) {
      return blocks;
    }
  }
  return [
    ParagraphBlock([TextRun(withoutHiddenControls(text))]),
  ];
}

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

  List<MessageBlock> blocks(List<md.Node> nodes, int depth) {
    final result = <MessageBlock>[];
    final inline = <md.Node>[];

    // Short list items hold text without a paragraph around it.
    void endParagraph() {
      if (inline.isEmpty) return;
      final paragraph = _paragraph(inline);
      if (paragraph != null) result.add(paragraph);
      inline.clear();
    }

    for (final node in nodes) {
      if (node is! md.Element || !_blockTags.contains(node.tag)) {
        inline.add(node);
        continue;
      }
      endParagraph();
      blockCount++;
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'p':
          final paragraph = _paragraph(children);
          if (paragraph != null) result.add(paragraph);
        case 'pre':
          result.add(_code(node));
        case 'blockquote':
          final inside = blocks(children, depth + 1);
          if (depth < _maxDepth) {
            result.add(QuoteBlock(inside));
          } else {
            result.addAll(inside);
          }
        case 'ul' || 'ol':
          blockCount += children.length;
          final items = [
            for (final item in children)
              blocks((item as md.Element).children ?? const [], depth + 1),
          ];
          if (depth < _maxDepth) {
            result.add(ListBlock(items, firstNumber: _firstNumber(node)));
          } else {
            result.addAll(items.expand((item) => item));
          }
      }
    }
    endParagraph();
    return result;
  }

  static const _blockTags = {'p', 'pre', 'blockquote', 'ul', 'ol'};

  static int? _firstNumber(md.Element list) => list.tag == 'ol'
      ? int.tryParse(list.attributes['start'] ?? '') ?? 1
      : null;

  static CodeBlock _code(md.Element pre) {
    final code = pre.children!.single as md.Element;
    final text = code.textContent;
    final language = (code.attributes['class'] ?? '').replaceFirst(
      'language-',
      '',
    );
    final rest = pre.attributes['data-metadata'];
    return CodeBlock(
      withVisibleControls(
        text.endsWith('\n') ? text.substring(0, text.length - 1) : text,
      ),
      withVisibleControls(rest == null ? language : '$language $rest'),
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
        final text = withoutHiddenControls(node.textContent);
        if (text.isNotEmpty) runs.add(_styled(style, text: text));
        continue;
      }
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'strong':
          _addRuns(runs, children, _styled(style, bold: true));
        case 'em':
          _addRuns(runs, children, _styled(style, italic: true));
        case 'code':
          final code = withVisibleControls(node.textContent);
          runs.add(_styled(style, text: code, code: true));
        case 'mention':
          runs.add(_styled(style, text: node.textContent, mention: true));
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

  static bool _sameAddress(String text, Uri uri) =>
      text == withoutHiddenControls(text) && parseWebLink(text) == uri;

  static TextRun _styled(
    TextRun style, {
    String text = '',
    bool bold = false,
    bool italic = false,
    bool code = false,
    bool mention = false,
    MessageLink? link,
  }) => TextRun(
    text,
    bold: bold || style.bold,
    italic: italic || style.italic,
    code: code,
    mention: mention,
    link: link ?? style.link,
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

/// A web address on its own. Nothing inside it counts as formatting.
class _BareLinkSyntax extends md.InlineSyntax {
  _BareLinkSyntax() : super(r'https?://[^\s<>\[\]"`]+', caseSensitive: false);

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
    final uri = parseWebLink(address);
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

/// `[label](address)`. Anything that is not a web link stays as typed.
class _LabelledLinkSyntax extends md.LinkSyntax {
  @override
  md.Node createNode(
    String destination,
    String? title, {
    required List<md.Node> Function() getChildren,
  }) {
    final uri = parseWebLink(destination);
    if (uri == null) {
      final rest = title == null ? destination : '$destination "$title"';
      return md.Element('span', [
        md.Text('['),
        ...getChildren(),
        md.Text(']($rest)'),
      ]);
    }
    return md.Element('a', getChildren(), {'href': uri.toString()});
  }
}

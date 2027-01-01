import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/markup.dart';

const _ana = '0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01';

/// Writes the blocks in a short form that is easy to compare.
String _show(List<MessageBlock> blocks) => blocks.map(_showBlock).join(' | ');

String _showBlock(MessageBlock block) => switch (block) {
  ParagraphBlock(:final runs) => runs.map(_showRun).join(),
  CodeBlock(:final code, :final info) => 'code[$info]($code)',
  QuoteBlock(:final blocks) => 'quote(${_show(blocks)})',
  ListBlock(:final items) => 'list(${items.map(_showItem).join('; ')})',
  TableBlock(:final rows) =>
    'table(${rows.map((row) => row.map((cell) => cell.map(_showRun).join()).join(', ')).join('; ')})',
};

String _showItem(ListItem item) => [?item.number, _show(item.blocks)].join(' ');

String _showRun(TextRun run) {
  final marks = [
    if (run.bold) 'b',
    if (run.italic) 'i',
    if (run.code) 'c',
    if (run.mention) '@',
    if (run.link case final link?)
      '${link.showsAddress ? 'link' : 'label'} ${link.uri}',
  ];
  return marks.isEmpty ? run.text : '{${marks.join(',')}:${run.text}}';
}

/// Everything a reader sees.
String _plain(List<MessageBlock> blocks) => [
  for (final block in blocks)
    switch (block) {
      ParagraphBlock(:final runs) => runs.map((run) => run.text).join(),
      CodeBlock(:final code, :final info) => '$info $code',
      QuoteBlock(:final blocks) => _plain(blocks),
      ListBlock(:final items) => [
        for (final item in items) '${item.number ?? ''} ${_plain(item.blocks)}',
      ].join(' '),
      TableBlock(:final rows) => [
        for (final row in rows)
          for (final cell in row) cell.map((run) => run.text).join(),
      ].join(' '),
    },
].join(' ');

String _parse(String text) => _show(parseMessage(text));

void main() {
  test('reads bold, italic and code', () {
    expect(_parse('a **b** *c* _d_ ***e***'), 'a {b:b} {i:c} {i:d} {b,i:e}');
    expect(_parse('run `a **b**` now'), 'run {c:a **b**} now');
    expect(_parse('snake_case_name 2*3*4'), 'snake_case_name 2*3*4');
  });

  test('keeps line breaks and splits paragraphs', () {
    expect(_parse('one\ntwo\n\nthree'), 'one\ntwo | three');
  });

  test('reads lists and quotes', () {
    expect(_parse('- a\n- b\n  - c'), 'list(a; b | list(c))');
    expect(_parse('3. a\n4. b'), 'list(3. a; 4. b)');
    expect(_parse('> a\n> **b**\n\nc'), 'quote(a\n{b:b}) | c');
  });

  test('keeps a reply out of the quote or list above it', () {
    expect(_parse('> quote\nmy reply'), 'quote(quote) | my reply');
    expect(_parse('> - a\nb'), 'quote(list(a)) | b');
    expect(_parse('> ```\n> a\nb'), 'quote(code[](a)) | b');
    expect(_parse('- a\nb'), 'list(a) | b');
    expect(_parse('- a\n  b\n\n  c\n\nd'), 'list(a\nb | c) | d');
  });

  test('keeps the numbers people typed', () {
    expect(_parse('1. yes\n3. no'), 'list(1. yes; 3. no)');
    expect(_parse('5) a\n\n3) b'), 'list(5) a; 3) b)');
    expect(_parse('1. a\n  - b\n2. c'), 'list(1. a | list(b); 2. c)');
    expect(_parse('1. a\n- b'), 'list(1. a) | list(b)');
    expect(_parse('in\n2019. Yes'), 'in | list(2019. Yes)');
  });

  test('reads code blocks and shows everything on the opening line', () {
    expect(
      _parse('```dart\nvar a;\n  b();\n```'),
      'code[dart](var a;\n  b();)',
    );
    expect(_parse('```\n<b>&amp;\n```'), 'code[](<b>&amp;)');
    expect(_parse('```rm -rf x\nhi\n```'), 'code[rm -rf x](hi)');
    expect(_parse('```\nnever closed'), 'code[](never closed)');
  });

  test('leaves everything else as typed', () {
    for (final text in [
      '# not a heading',
      'title\n---',
      '---',
      '<b>x</b> <script>alert(1)</script> &amp; <!-- hidden -->',
      '| a | b |\n|---|---|\n| 1 | 2 |',
      '    four spaces',
      '[a]: /x\n[a]',
      '[^1]: note [^1]',
      'a@b.example',
      '5*3 and 4*2',
      r'¯\_(ツ)_/¯',
      '+ 1 to that',
      '- - -',
      '-',
      '123456789. a',
      '<@nobody>',
    ]) {
      expect(_parse(text), text);
    }
  });

  test('never loads an image', () {
    expect(
      _parse('![cat](https://x.example/cat.png)'),
      '!{label https://x.example/cat.png:cat}',
    );
  });

  test('finds addresses without the punctuation around them', () {
    expect(
      _parse('see https://a.example/b_c_d.'),
      'see {link https://a.example/b_c_d:https://a.example/b_c_d}.',
    );
    expect(
      _parse('(https://a.example/x_(y))'),
      '({link https://a.example/x_(y):https://a.example/x_(y)})',
    );
    expect(
      _parse('**https://a.example** <https://b.example>'),
      '{b,link https://a.example:https://a.example} '
      '<{link https://b.example:https://b.example}>',
    );
    expect(_parse('xhttps://a.example'), 'xhttps://a.example');
  });

  test('opens the whole address or none of it', () {
    const address = 'https://a.example/?a[]=1&b[0]=2';
    final runs = (parseMessage('$address.').single as ParagraphBlock).runs;
    expect(runs.first.text, address);
    expect(runs.first.link!.uri, Uri.parse(address));
    expect(_parse('https://a.example/?a[=1'), 'https://a.example/?a[=1');
    expect(
      _parse('“https://a.example/x”。'),
      '“{link https://a.example/x:https://a.example/x}”。',
    );
  });

  test('marks links whose text is not their address', () {
    expect(
      _parse('[**my** site](https://a.example/)'),
      '{b,label https://a.example/:my}{label https://a.example/: site}',
    );
    expect(
      _parse('[https://bank.example](https://evil.example)'),
      '{label https://evil.example:https://bank.example}',
    );
    expect(
      _parse('[https://a.example](https://a.example)'),
      '{link https://a.example:https://a.example}',
    );
    for (final empty in ['', ' ', '\u202E']) {
      expect(
        _parse('[$empty](https://a.example)'),
        '{link https://a.example:https://a.example}',
      );
    }
  });

  test('shows links it will not open as typed', () {
    for (final text in [
      '[x](javascript:alert)',
      '[x](https://bank.example@evil.example)',
      'https://bank.example@evil.example/*a*b*',
      'list[i](x "y")',
      'ops[i](<int>)',
      'f[i]( x )',
      "[x](https://a.example 'z')",
    ]) {
      expect(_parse(text), text);
    }
  });

  test('reads mentions, but not in code', () {
    expect(_parse('hi <@$_ana>!'), 'hi {@:$_ana}!');
    expect(_parse('`<@$_ana>`'), '{c:<@$_ana>}');
  });

  test('drops characters that reorder text, and shows them in code', () {
    expect(_parse('a\u202Eb\u2066c\u0007'), 'abc');
    expect(_parse('`a\u202Eb`'), '{c:a\uFFFDb}');
    expect(_parse('```\na\u2066b\n```'), 'code[](a\uFFFDb)');
    expect(_parse('שלום \u200Fعربي'), 'שלום \u200Fعربي');
  });

  test('never loses a letter or number someone typed', () {
    const pieces = [
      '*', '**', '_', '`', '``', '```', '\n', '\n\n', '\n  ', '> ', '- ', //
      '\n1. ', '\n22) ', '[', ']', '(', ')', '](x7)', '](y "z")', '](<k>)', //
      'https://q.example/', '?a[]=1', '\\', ' ', 'a', '5*3', '<', '&', //
      '~~~', '\t', '+ ', '#', '!',
    ];
    final other = RegExp('[^A-Za-z0-9]');
    final random = Random(9);
    for (var i = 0; i < 20000; i++) {
      final text = List.generate(
        1 + random.nextInt(14),
        (_) => pieces[random.nextInt(pieces.length)],
      ).join();
      final shown = _plain(parseMessage(text));
      expect(
        shown.replaceAll(other, ''),
        text.replaceAll(other, ''),
        reason: text,
      );
    }
  });

  test('gives up on formatting that would be slow to draw', () {
    for (final text in [
      '${'>' * 100} deep',
      '${'- ' * 100}deep',
      '- a\n' * 1000,
      '*a* ' * 2000,
    ]) {
      expect(parseMessage(text), hasLength(1));
      expect(_parse(text), text);
    }
    expect(_parse('${'> ' * 9}a'), '${'> ' * 9}a');
    expect(_parse('${'> ' * 8}a'), '${'quote(' * 8}a${')' * 8}');
  });

  group('a link to a line', () {
    const link = 'null9://voice.example.org/message/m1/f1#L1204';
    List<TextRun> runs(String text, {bool hasLineLinks = true}) =>
        (parseMessage(text, hasLineLinks: hasLineLinks).single
                as ParagraphBlock)
            .runs;

    test('shows as words', () {
      final [before, line, after] = runs('see $link.');
      expect((before.text, after.text), ('see ', '.'));
      expect(line.text, 'Line 1,204 of a file');
      expect('${line.link!.uri}', link);
    });

    test('stays as typed where it is none', () {
      expect(runs(link, hasLineLinks: false).single.link, isNull);
      for (final text in [
        'x$link',
        '${link}x',
        '`$link`',
        '[label]($link)',
        'null9://voice.example.org/invite#abcdefghijklmnopq',
      ]) {
        expect(
          runs(text).every((run) => run.link == null),
          isTrue,
          reason: text,
        );
      }
    });

    test('can not hide in the text of another link', () {
      final all = runs('[$link](https://a.example)');
      expect(all.map((run) => run.link?.uri.host).toSet(), {'a.example'});
      expect(all.map((run) => run.text).join(), link);
    });
  });
}

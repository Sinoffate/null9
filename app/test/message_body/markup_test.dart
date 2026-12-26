import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/markup.dart';

const _ana = '0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01';

/// Writes the blocks in a short form that is easy to compare.
String _show(List<MessageBlock> blocks) => blocks.map(_showBlock).join(' | ');

String _showBlock(MessageBlock block) => switch (block) {
  ParagraphBlock(:final runs) => runs.map(_showRun).join(),
  CodeBlock(:final code, :final info) => 'code[$info]($code)',
  QuoteBlock(:final blocks) => 'quote(${_show(blocks)})',
  ListBlock(:final items, :final firstNumber) =>
    'list${firstNumber ?? ''}(${items.map(_show).join('; ')})',
};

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

String _parse(String text) => _show(parseMessage(text));

void main() {
  test('reads bold, italic and code', () {
    expect(_parse('a **b** *c* _d_ ***e***'), 'a {b:b} {i:c} {i:d} {b,i:e}');
    expect(_parse('run `a **b**` now'), 'run {c:a **b**} now');
    expect(_parse('snake_case_name 2*3*4'), 'snake_case_name 2{i:3}4');
  });

  test('keeps line breaks and splits paragraphs', () {
    expect(_parse('one\ntwo\n\nthree'), 'one\ntwo | three');
  });

  test('reads lists and quotes', () {
    expect(_parse('- a\n- b\n  - c'), 'list(a; b | list(c))');
    expect(_parse('3. a\n4. b'), 'list3(a; b)');
    expect(_parse('> a\n> **b**\n\nc'), 'quote(a\n{b:b}) | c');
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

  test('marks links whose text is not their address', () {
    expect(
      _parse('[**my** site](https://a.example/ "hi")'),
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
    expect(_parse('> > > > > > > > > a'), '${'quote(' * 6}a${')' * 6}');
  });
}

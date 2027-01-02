import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/markup.dart';
import 'package:null9/message_body/spoilers.dart';

/// The words of a message that show while its spoilers are covered.
String _shown(String text) => _wordsOf(parseMessage(text, hasSpoilers: true));

String _wordsOf(List<MessageBlock> blocks) => [
  for (final block in blocks)
    switch (block) {
      ParagraphBlock(:final runs) => [
        for (final run in runs) run.spoiler == null ? run.text : '#',
      ].join(),
      CodeBlock(:final spoiler, :final code) => spoiler == null ? code : '#',
      QuoteBlock(:final blocks) => _wordsOf(blocks),
      ListBlock(:final items) => [
        for (final item in items) _wordsOf(item.blocks),
      ].join('/'),
    },
].join('/');

void main() {
  test('finds the same as the server', () {
    final cases = jsonDecode(
      File('../server/src/spoilers.json').readAsStringSync(),
    ) as List;
    for (final [String text, String hidden] in cases.cast<List>()) {
      expect(withoutSpoilers(text), hidden, reason: jsonEncode(text));
    }
  });

  test('a message built to be slow is not', () {
    for (final text in [
      '||' * 4000,
      '`a``b' * 1600,
      '```\n' * 2000,
      '||a\n${'```a\n' * 1600}',
      '||a||' * 1600,
      '||`a`|| ' * 1000,
      '||```\na\n```||\n' * 480,
      '||_a_|| **||b||** ' * 440,
      [for (var n = 1; n < 125; n++) '${'`' * n} '].join(),
    ]) {
      final watch = Stopwatch()..start();
      spoilersIn(text);
      expect(watch.elapsedMilliseconds, lessThan(300));
      watch.reset();
      parseMessage(text, hasSpoilers: true);
      expect(watch.elapsedMilliseconds, lessThan(1000), reason: text);
    }
  });

  test('covers everything between the bars', () {
    for (final (text, shown) in [
      ('The end: ||he burns the map||!', 'The end: #!'),
      ('||**bold** _it_||', '###'),
      ('**a ||b** c||', 'a ##'),
      ('_a ||_b_||_', 'a #'),
      ('||https://a.example/x||.', '#.'),
      ('||[a](https://a.example)||', '#'),
      ('[a ||b||](https://a.example)', 'a #'),
      ('||one\n\n- two\n- three|| four', '#/#/# four'),
      ('||one\n```\ntwo\n```\nthree||', '#/#/#'),
      ('`a || b` ||c||', 'a || b #'),
      ('```\na || b\n```\n||c||', 'a || b/#'),
      ('a || b', 'a || b'),
      // Code right beside the bars.
      ('||one\n```\ntwo || 2\n\nthree\n```|| four', '#/#/four'),
      ('||```\none\n\ntwo\n```||', '#'),
      ('> ||```\n> one\n>\n> two\n> ```|| three', '#/three'),
      ('- ||```\n  one\n\n  two\n  ```||\n- three', '#/three'),
      ('||one\n```\ntwo\n\nthree||', '#/#'),
    ]) {
      expect(_shown(text), shown, reason: jsonEncode(text));
    }
  });

  test('a message that is hard to read shows no spoiler', () {
    for (final text in [
      '[a](https://a.example/||b) secret||',
      '[||](https://a.example) secret||',
      '[a](https://a.example "||t") secret||',
      '${'> ' * 30}a ||secret||',
      '${'*a* ' * 2500}||secret||',
      'a\u0003 ||\u0003secret||',
      '||\u0002a\u0003 secret||',
      '<@||secret||>',
    ]) {
      final shown = _shown(text);
      expect(shown, isNot(contains('secret')), reason: jsonEncode(text));
      expect(shown, contains('#'));
      expect(shown, isNot(matches('[\u0002\u0003]')));
    }
  });

  test('a link has nothing in its address that is hidden', () {
    final ParagraphBlock(:runs) =
        parseMessage(
              'https://a.example/[x||y]secret||',
              hasSpoilers: true,
            ).single
            as ParagraphBlock;
    expect(runs.map((run) => '${run.link?.uri}'), everyElement('null'));
  });

  test('a message with very many spoilers has one cover', () {
    expect(_shown('||a|| b ' * 300), ('# b ' * 300).trim());
    expect(_shown('||a|| b ' * 301), '#');
  });

  test('two spoilers are two', () {
    final ParagraphBlock(:runs) =
        parseMessage('||a *b*|| ||c||', hasSpoilers: true).single
            as ParagraphBlock;
    expect(runs[0].spoiler, same(runs[1].spoiler));
    expect(runs.last.spoiler, isNot(same(runs[0].spoiler)));
  });

  test('without the switch, the bars are text', () {
    final ParagraphBlock(:runs) =
        parseMessage('||a||').single as ParagraphBlock;
    expect((runs.single.text, runs.single.spoiler), ('||a||', null));
  });
}

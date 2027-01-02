import 'package:flutter_test/flutter_test.dart';
import 'package:null9/link_previews/message_links.dart';

void main() {
  List<String> links(String body) => [
    for (final found in previewLinks(body)) found.typed,
  ];

  test('finds links wherever people write them', () {
    expect(links('see https://a.example/x?y=1, and [b](https://b.example)'), [
      'https://a.example/x?y=1',
      'https://b.example',
    ]);
    expect(links('> https://a.example\n\n- **https://b.example**'), [
      'https://a.example',
      'https://b.example',
    ]);
  });

  test('gives an address as it was typed', () {
    for (final (body, typed) in [
      ('see https://Example.com.', 'https://Example.com'),
      ('HTTPS://a.example/x', 'HTTPS://a.example/x'),
      ('(https://a.example/größe)', 'https://a.example/größe'),
      ('[x](https://A.example/b_(c))', 'https://A.example/b_(c)'),
      ('[x](https://A.example/b)c', 'https://A.example/b'),
      ('**https://A.example**', 'https://A.example'),
    ]) {
      expect(links(body), [typed], reason: body);
    }
  });

  test('takes each page once, and three at most', () {
    expect(links('https://a.example#one https://a.example#two'), [
      'https://a.example#one',
    ]);
    expect(
      links([for (var i = 0; i < 5; i++) 'https://$i.example'].join(' ')),
      ['https://0.example', 'https://1.example', 'https://2.example'],
    );
  });

  test('leaves out code, spoilers and odd addresses', () {
    for (final body in [
      'nothing here',
      '`https://a.example`',
      '```\nhttps://a.example\n```',
      '||look: https://a.example ||',
      '||`x||y` https://a.example ||',
      'https://bank.example@a.example',
      'https://аpple.example',
      'ftp://a.example',
    ]) {
      expect(links(body), isEmpty, reason: body);
    }
    expect(links('||https://a.example|| https://b.example'), [
      'https://b.example',
    ]);
  });

  test('what stands right beside a spoiler makes no address with it', () {
    for (final body in [
      '||https://a.example/secret||x',
      '||https://a.example/secret||/x',
      '||https://a.example/secret||||x||',
    ]) {
      expect(links(body), isEmpty, reason: body);
    }
    expect(links('https://a.example/x||secret||'), ['https://a.example/x']);
    // One that stands open too is not hidden.
    expect(links('||https://a.example/secret|| https://a.example'), [
      'https://a.example',
    ]);
  });
}

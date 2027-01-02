import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/channel_copy/page_text.dart';

import 'page_check.dart';

void main() {
  test('text stays text', () {
    expect(
      Html.text('''<img src=x onerror="a">&amp;'\u0000\u202Eb''').code,
      '&lt;img src=x onerror=&quot;a&quot;&gt;&amp;amp;&#39;b',
    );
  });

  test('half a character does not reach the file', () {
    expect(utf8.encode(Html.text('a\uD800b').code), utf8.encode('a\uFFFDb'));
  });

  test('attributes can not be left', () {
    expect(
      Html.tag(Tag.span, className: '"><script>', id: "' x", const []).code,
      '<span class="&quot;&gt;&lt;script&gt;" id="&#39; x"></span>',
    );
  });

  test(
    'a link leads only to the web, and says nothing of where it came from',
    () {
      expect(
        Html.link(Uri.parse('https://a.example/?a=1&b="c"'), const []).code,
        '<a href="https://a.example/?a=1&amp;b=%22c%22" '
        'rel="noopener noreferrer"></a>',
      );
      for (final bad in [
        'javascript:alert(1)',
        'data:text/html,a',
        'file:///etc/passwd',
        '//a.example',
        'mailto:a@a.example',
        'https://a@b.example',
      ]) {
        final text = Html.link(Uri.parse(bad), [Html.text('x')]).code;
        expect(text, 'x', reason: bad);
      }
    },
  );

  test('a file is found whatever its name has in it', () {
    expect(
      localAddress('files', "a #1?&'\"/..%.txt.saved"),
      'files/a%20%231%3F%26%27%22%2F..%25.txt.saved',
    );
  });

  test(
    'a page holds the rule before anything else, and the hash of its style',
    () {
      final page = pageOf(title: 'a</title><script>', body: [Html.text('b')]);
      expectHarmless(page);
      final style = RegExp(
        '<style>(.*)</style>',
        dotAll: true,
      ).firstMatch(page)![1]!;
      final hash = base64.encode(sha256.convert(utf8.encode(style)).bytes);
      expect(page, contains("style-src 'sha256-$hash'"));
      expect(page, contains("default-src 'none'"));
      expect(page, contains('<meta name="referrer" content="no-referrer">'));
      expect(page, isNot(contains('STYLE')));
      expect(style, isNot(contains('url(')));
    },
  );
}

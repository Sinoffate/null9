import 'package:flutter_test/flutter_test.dart';

/// Reads a page as a browser does, as far as our own pages go, and fails on anything that the
/// app never writes on purpose. It shares no code with what writes the pages.
void expectHarmless(String page) {
  const tags = {
    'html',
    'head',
    'meta',
    'title',
    'style',
    'body',
    'main',
    'nav',
    'h1',
    'h2', //
    'p', 'div', 'span', 'strong', 'em', 'code', 'pre', 'blockquote', 'ul', 'ol',
    'li', 'a', 'img', 'audio', 'video', 'details', 'summary', 'br',
  };
  const attributes = {
    'lang', 'charset', 'name', 'content', 'http-equiv', 'class', 'id', 'dir', //
    'href', 'rel', 'src', 'alt', 'width', 'height', 'loading', 'controls',
    'preload', 'value',
  };
  const start =
      '<!doctype html><html lang="en"><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy"';
  expect(page, startsWith(start));
  final attribute = RegExp(r' ([a-z-]+)(?:="([^"<>]*)")?');
  final tag = RegExp(r'</?([a-z][a-z0-9]*)((?: [a-z-]+(?:="[^"<>]*")?)*)>');
  var at = '<!doctype html>'.length;
  var styles = 0;
  while (at < page.length) {
    final next = page.indexOf('<', at);
    final text = page.substring(at, next < 0 ? page.length : next);
    expect(text, isNot(contains('>')));
    if (next < 0) break;
    final found = tag.matchAsPrefix(page, next);
    if (found == null) {
      fail('Not one of our tags: ${page.substring(next).split('\n').first}');
    }
    final name = found[1]!;
    expect(tags, contains(name));
    for (final one in attribute.allMatches(found[2]!)) {
      expect(attributes, contains(one[1]));
      final value = one[2] ?? '';
      if (one[1] == 'http-equiv') expect(value, 'Content-Security-Policy');
      if (one[1] == 'src') {
        expect(value, matches(r'^(pictures|files)/[^/:]+$'));
      }
      if (one[1] == 'href') {
        expect(
          value,
          matches(
            r'^(https?://[^\s]+|(pictures|files)/[^/:]+|[a-z0-9-]+\.html(#[mt]\d+)?)$',
          ),
        );
      }
    }
    at = found.end;
    if (name == 'style' && !found[0]!.startsWith('</')) {
      styles++;
      at = page.indexOf('</style>', at);
    }
  }
  expect(styles, 1);
  // What turns text around, or hides.
  expect(
    page,
    isNot(
      matches(
        '[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u202A-\u202E\u2066-\u2069]',
      ),
    ),
  );
}

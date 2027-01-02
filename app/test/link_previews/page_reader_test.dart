import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/link_previews/page_reader.dart';

void main() {
  PageFacts? read(String page, {String? charset}) =>
      readPage(utf8.encode(page), charset: charset);

  test('reads what a page says about itself', () {
    expect(
      read('''
<!DOCTYPE html><html><head>
<!-- <title>Not this</title> -->
<script>var x = "<title>Nor this</title>";</script>
<TITLE>Peaks | Maps</TITLE>
<meta name="description" content="Second choice">
<META content='Snow &amp; peaks' property=og:title />
<meta property="og:description" content="A map
   for 24&nbsp;players">
<meta property="og:image" content="/peaks.jpg?a=1&amp;b=2">
</head><body><meta property="og:title" content="Too late"></body></html>'''),
      (
        title: 'Snow & peaks',
        description: 'A map for 24 players',
        picture: '/peaks.jpg?a=1&b=2',
      ),
    );
    expect(read('<title>Only &#8220;this&#x201D;</title>'), (
      title: 'Only “this”',
      description: '',
      picture: null,
    ));
  });

  test('has nothing to show without a title', () {
    for (final page in [
      '',
      'plain words',
      '<title> </title>',
      '<title>never closed',
      '<meta property="og:title" content="cut o',
      '<meta property="og:title" content="&#8203;&#xFEFF;">',
      '<meta property="og:description" content="Words">',
      '<!-- <title>x</title>',
    ]) {
      expect(read(page), isNull, reason: page);
    }
  });

  test('takes out what hides or turns text around, and cuts what is long', () {
    final long = 'ä' * 500;
    final facts = read(
      '<title>a\u202Eb\u200Dc\u0007\u3164\u{E0041} d</title>'
      '<meta name=description content="$long">',
    )!;
    expect(facts.title, 'abc d');
    expect(facts.description, '${'ä' * 299}…');
    expect(plainLine('🎧' * 6, 5), '🎧🎧🎧🎧…');
    // Never half of a character.
    expect(read('<title>&#xD83D;x&#1114112;</title>')!.title, 'x');
  });

  test('reads older pages, and leaves those it does not know', () {
    final western = Uint8List.fromList([
      ...ascii.encode('<meta charset="windows-1252"><title>'),
      ...[0x93, 0xE9, 0x94],
      ...ascii.encode('</title>'),
    ]);
    expect(readPage(western)!.title, '“é”');
    expect(readPage(western, charset: 'utf-8')?.title, isNull);
    expect(read('<title>x</title>', charset: 'shift_jis'), isNull);
  });

  test('is done at once with a page made to be slow', () {
    const size = 512 * 1024;
    final clock = Stopwatch()..start();
    // One tag with a long row of something.
    for (final part in [' ', '/', '\n', ' /', '=', '"', 'a ', 'a = ']) {
      for (final start in ['<a', '<meta', '<title']) {
        read('$start${part * (size ~/ part.length)}');
      }
    }
    for (final part in [
      '<',
      '<a ',
      '<meta ',
      '<meta a=',
      '<meta charset ',
      '<!--',
      '<script>',
      '<title',
      '&',
      ' ',
      '<meta content="',
      "='",
      'a=',
      '/',
    ]) {
      read(part * (size ~/ part.length));
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
  });
}

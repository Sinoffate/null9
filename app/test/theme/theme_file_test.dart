import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/theme_file.dart';

void main() {
  const mine = Look(
    name: 'Zoë’s night 夜 🌙',
    list: Color(0xFF010203),
    background: Color(0xFF0A0B0C),
    text: Color(0xFFFFFFFF),
    accent: Color(0xFF00FF00),
    side: ListSide.right,
    spacing: Spacing.compact,
    corners: Corners.square,
    textSize: TextSize.large,
  );

  Look read(String text) => readTheme(utf8.encode(text));
  Matcher refuses([String about = 'not a Null9 theme']) => throwsA(
    isA<ThemeFileException>().having(
      (e) => e.message,
      'message',
      contains(about),
    ),
  );

  /// [mine] as a file, after [change].
  String changed(void Function(Map<String, dynamic> json) change) {
    final json = jsonDecode(writeTheme(mine)) as Map<String, dynamic>;
    change(json);
    return jsonEncode(json);
  }

  test('reads back what it wrote', () {
    for (final look in [mine, ...Look.readyMade]) {
      expect(read(writeTheme(look)), look);
    }
  });

  final hostile = <String, String>{
    'nothing': '',
    'no JSON': 'body { color: red }',
    'cut off': writeTheme(mine).substring(0, 60),
    'a list': '[]',
    'null': 'null',
    'an unknown field': changed((json) => json['url'] = 'https://a.example'),
    'an unknown colour': changed((json) => json['colors']['leave'] = '#000000'),
    'an unknown layout': changed((json) => json['layout']['css'] = 'x'),
    'a missing field': changed((json) => json.remove('layout')),
    'a missing colour': changed((json) => json['colors'].remove('text')),
    'a colour as a number': changed((json) => json['colors']['text'] = 5),
    'a see-through colour': changed(
      (json) => json['colors']['text'] = '#00ffffff',
    ),
    'a colour by address': changed(
      (json) => json['colors']['text'] = 'url(https://a.example)',
    ),
    'a colour with a second line': changed(
      (json) => json['colors']['text'] = '#ffffff\n',
    ),
    'an unknown size': changed((json) => json['layout']['text_size'] = 'huge'),
    'a size as a number': changed((json) => json['layout']['text_size'] = 900),
    'no name': changed((json) => json['name'] = ' '),
    'a name as a list': changed((json) => json['name'] = ['a']),
    'a long name': changed((json) => json['name'] = 'a' * 41),
    'a name over two lines': changed((json) => json['name'] = 'a\nb'),
    'a name that turns text around': changed(
      (json) => json['name'] = 'a\u202Eb',
    ),
    'version 0': changed((json) => json['null9_theme'] = 0),
    'a version as text': changed((json) => json['null9_theme'] = '1'),
    'deep nesting': '[' * 60000,
  };
  for (final MapEntry(key: name, value: text) in hostile.entries) {
    test('refuses $name', () => expect(() => read(text), refuses()));
  }

  test('refuses text that is not UTF-8', () {
    expect(() => readTheme([0xFF, 0xFE, 0x00]), refuses());
  });

  test('says when a theme needs a newer app', () {
    final later = changed((json) => json['null9_theme'] = 2);
    expect(() => read(later), refuses('newer version'));
  });

  test('refuses a large file, without reading all of it', () async {
    final padded = writeTheme(Look.standard).padRight(largestThemeFile);
    expect(read(padded), Look.standard);
    expect(() => read('$padded '), refuses('too large'));

    var parts = 0;
    Stream<List<int>> endless() async* {
      while (true) {
        parts++;
        yield List.filled(1024, 32);
      }
    }

    await expectLater(readThemeBytes(endless()), refuses('too large'));
    expect(parts, 65);
  });
}

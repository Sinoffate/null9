import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/theme_file.dart';
import 'package:null9/theme/theme_picture.dart';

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

  final drawn = mine.copyWith(
    scene: Scene.city,
    sceneColour: const Color(0xFF102030),
  );

  final pictured = mine.copyWith(
    picture: ThemePicture.check(
      writeBackdrop(Uint8List.fromList(List.filled(24, 200)), 3, 2, bits: 0),
    ),
  );

  Look read(String text) => readThemeHere(utf8.encode(text));
  Matcher refuses([String about = 'not a Null9 theme']) => throwsA(
    isA<ThemeFileException>().having(
      (e) => e.message,
      'message',
      contains(about),
    ),
  );

  /// [look] as a file, after [change].
  String changed(
    void Function(Map<String, dynamic> json) change, [
    Look look = mine,
  ]) {
    final json = jsonDecode(writeTheme(look)) as Map<String, dynamic>;
    change(json);
    return jsonEncode(json);
  }

  String redrawn(void Function(Map<String, dynamic> backdrop) change) =>
      changed(
        (json) => change(json['backdrop'] as Map<String, dynamic>),
        drawn,
      );

  test('names a file so that every system takes it', () {
    expect(
      [
        'Night train',
        '../Zoë: 夜',
        '夜',
        '--',
      ].map((name) => themeFileName(mine.copyWith(name: name))),
      ['night-train', 'zo', 'theme', 'theme'],
    );
  });

  test('reads back what it wrote', () {
    for (final look in [
      mine,
      drawn,
      mine.copyWith(corners: Corners.raised),
      drawn.copyWith(corners: Corners.raised),
      pictured,
      pictured.copyWith(corners: Corners.raised),
      ...Look.readyMade,
    ]) {
      expect(read(writeTheme(look)), look);
    }
  });

  test('stays readable for older apps when it has no backdrop', () {
    final json = jsonDecode(writeTheme(mine)) as Map<String, dynamic>;
    expect(json['null9_theme'], 1);
    expect(json, isNot(contains('backdrop')));
    expect(jsonDecode(writeTheme(drawn))['null9_theme'], 2);
    expect(jsonDecode(writeTheme(pictured))['null9_theme'], 3);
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
    'a backdrop in version 1': changed(
      (json) => json['null9_theme'] = 1,
      drawn,
    ),
    'version 2 with nothing new': changed((json) => json['null9_theme'] = 2),
    'raised corners in version 1': changed(
      (json) => json['layout']['corners'] = 'raised',
    ),
    'a backdrop as text': changed((json) => json['backdrop'] = 'city', drawn),
    'an unknown backdrop': redrawn((backdrop) => backdrop['scene'] = 'beach'),
    'a backdrop that is none': redrawn(
      (backdrop) => backdrop['scene'] = 'none',
    ),
    'a backdrop by address': redrawn(
      (backdrop) => backdrop['scene'] = 'https://a.example/a.png',
    ),
    'a backdrop with more in it': redrawn(
      (backdrop) => backdrop['image'] = 'a.png',
    ),
    'a backdrop without a colour': redrawn(
      (backdrop) => backdrop.remove('color'),
    ),
    'a see-through backdrop': redrawn(
      (backdrop) => backdrop['color'] = '#00102030',
    ),
    'version 3 without a picture': changed(
      (json) => json['null9_theme'] = 3,
      drawn,
    ),
    'a picture in version 2': changed(
      (json) => json['null9_theme'] = 2,
      pictured,
    ),
    'a picture by address': changed(
      (json) => json['backdrop'] = {'picture': 'https://a.example/a.png'},
      pictured,
    ),
    'a picture that is another file': changed(
      (json) =>
          json['backdrop'] = {'picture': base64Encode(utf8.encode('GIF89a'))},
      pictured,
    ),
    'a picture as a list': changed(
      (json) => json['backdrop'] = {
        'picture': [1, 2],
      },
      pictured,
    ),
    'a picture and a scene': changed(
      (json) => json['backdrop']['scene'] = 'city',
      pictured,
    ),
    'deep nesting': '[' * 60000,
    'deeper nesting': '[' * 900000,
  };
  for (final MapEntry(key: name, value: text) in hostile.entries) {
    test('refuses $name', () => expect(() => read(text), refuses()));
  }

  test('refuses text that is not UTF-8', () {
    expect(() => readThemeHere([0xFF, 0xFE, 0x00]), refuses());
  });

  test('says when a theme needs a newer app', () {
    final later = changed((json) => json['null9_theme'] = 4);
    expect(() => read(later), refuses('newer version'));
  });

  test('unpacks every picture away from the thread that draws', () async {
    // It packs so small that the file could be one without a picture.
    const side = backdropSide;
    final plain = pictured.copyWith(
      picture: ThemePicture.check(
        writeBackdrop(Uint8List(side * side * 4), side, side, bits: 0),
      ),
    );
    final bytes = utf8.encode(writeTheme(plain));
    expect(bytes.length, lessThan(largestPlainTheme));
    // Only another thread gives this one time for its own events.
    var hadTime = false;
    Timer.run(() => hadTime = true);
    expect(await readTheme(bytes), plain);
    expect(hadTime, isTrue);
  });

  test('refuses a large file, without reading all of it', () async {
    final padded = writeTheme(Look.standard).padRight(largestPlainTheme);
    expect(read(padded), Look.standard);
    expect(() => read('$padded '), refuses('too large'));

    // Only a picture makes room for more, and not without end.
    final plainName = pictured.copyWith(name: 'Mine');
    final large = writeTheme(plainName).padRight(largestThemeFile);
    expect(read(large), plainName);
    expect(await readTheme(utf8.encode(large)), plainName);
    expect(() => read('$large '), refuses('too large'));
    await expectLater(
      readTheme(utf8.encode(padded.padRight(largestThemeFile))),
      refuses('too large'),
    );

    var parts = 0;
    Stream<List<int>> endless() async* {
      while (true) {
        parts++;
        yield List.filled(1024, 32);
      }
    }

    await expectLater(readThemeBytes(endless()), refuses('too large'));
    expect(parts, largestThemeFile ~/ 1024 + 1);
  });
}

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/person_looks.dart';
import 'package:null9/theme/palette.dart';

void main() {
  test('starts with the dark look', () {
    expect(Look.standard.name, 'Null9 dark');
    expect(Look.readyMade.first, Look.standard);
    expect(Palette.of(Look.standard).brightness, Brightness.dark);
  });

  test('works out the colours that the mockups use', () {
    final palette = Palette.of(Look.standard);
    expect(palette.main, const Color(0xFF122022));
    expect(palette.list, const Color(0xFF0D2B2F));
    expect(palette.bar, const Color(0xFF091E21));
    expect(palette.accent, const Color(0xFFFFD24D));
  });

  test('gives names the colours that were drawn, on dark and on light', () {
    final dark = Palette.of(Look.standard), light = Palette.of(Look.light);
    for (final effect in NameEffect.values) {
      expect(dark.effectOnMain(effect), effect.onDark, reason: effect.name);
      expect(light.effectOnMain(effect), effect.onLight, reason: effect.name);
      expect(dark.effectOnList(effect), effect.onDark, reason: effect.name);
    }
  });

  test('knows the contrast between two colours', () {
    const black = Color(0xFF000000), white = Color(0xFFFFFFFF);
    expect(contrast(black, white), closeTo(21, 0.01));
    expect(contrast(white, black), closeTo(21, 0.01));
    expect(contrast(white, white), closeTo(1, 0.01));
  });

  test('draws a backdrop only for a look that has one', () {
    final plain = Palette.of(Look.standard);
    expect(plain.art, plain.main);
    expect(plain.artAccent, plain.main);
    for (final look in Look.readyMade.where((l) => l.scene != Scene.none)) {
      final p = Palette.of(look);
      expect(p.art, isNot(p.main), reason: look.name);
      expect(p.artAccent, isNot(p.main), reason: look.name);
    }
  });

  // Nobody may be able to hide a warning or a call control with a theme.
  final looks = {
    for (final look in Look.readyMade) look.name: look,
    for (final colour in const [
      Color(0xFF000000),
      Color(0xFF777777),
      Color(0xFFFF927C),
      Color(0xFFFFFFFF),
    ])
      'all one colour, $colour': Look(
        name: 'Hidden',
        list: colour,
        background: colour,
        text: colour,
        accent: colour,
      ),
    // A backdrop in the colour of the text, or in one as strong as it can be.
    for (final (back, text) in const [
      (Color(0xFF000000), Color(0xFFFFFFFF)),
      (Color(0xFFFFFFFF), Color(0xFF000000)),
      (Color(0xFF777777), Color(0xFFFFFFFF)),
      (Color(0xFF200040), Color(0xFFFFFF00)),
    ])
      for (final colour in [text, const Color(0xFFFF0000)])
        'backdrop $colour behind $text on $back': Look(
          name: 'Loud',
          list: back,
          background: back,
          text: text,
          accent: colour,
          scene: Scene.grid,
          sceneColour: colour,
        ),
  };
  for (final MapEntry(key: name, value: look) in looks.entries) {
    test('stays readable: $name', () {
      final p = Palette.of(look);
      final pairs = {
        'text on main': (p.text, p.main),
        'text on panel': (p.text, p.panel),
        'muted on main': (p.muted, p.main),
        'muted on panel': (p.muted, p.panel),
        'text on code': (p.text, p.code),
        'warning on main': (p.warning, p.main),
        'danger on main': (p.danger, p.main),
        'list text on list': (p.listText, p.list),
        'list text on selection': (p.listText, p.selection),
        'list muted on list': (p.listMuted, p.list),
        'list text on bar': (p.listText, p.bar),
        'list muted on bar': (p.listMuted, p.bar),
        'list accent on bar': (p.listAccent, p.bar),
        'list accent on list': (p.listAccent, p.list),
        'text on accent': (p.onAccent, p.accent),
        'text on leave': (p.onLeave, p.leave),
        // The strongest colours of a backdrop, and one on the way there.
        for (final art in [
          p.art,
          p.artAccent,
          Color.lerp(p.main, p.art, 0.5)!,
          Color.lerp(p.art, p.artAccent, 0.5)!,
        ]) ...{
          'text on art $art': (p.text, art),
          'muted on art $art': (p.muted, art),
          'warning on art $art': (p.warning, art),
          'danger on art $art': (p.danger, art),
          'role on art $art': (p.roleOnMain(const Color(0xFF808080))!, art),
        },
        for (final role in const [
          Color(0xFF000000),
          Color(0xFF000080),
          Color(0xFFFF0000),
          Color(0xFF808080),
          Color(0xFFFFFFFF),
        ]) ...{
          '$role on main': (p.roleOnMain(role)!, p.main),
          '$role on panel': (p.roleOnMain(role)!, p.panel),
          '$role on list': (p.roleOnList(role)!, p.list),
        },
        for (final effect in NameEffect.values) ...{
          for (final (end, colour) in p.effectOnMain(effect).indexed) ...{
            '$effect $end on main': (colour, p.main),
            '$effect $end on panel': (colour, p.panel),
            '$effect $end on art': (colour, p.art),
          },
          for (final (end, colour) in p.effectOnList(effect).indexed)
            '$effect $end on list': (colour, p.list),
        },
      };
      for (final MapEntry(key: pair, value: (front, back)) in pairs.entries) {
        expect(
          contrast(front, back),
          greaterThanOrEqualTo(4.5),
          reason: '$pair: $front on $back',
        );
      }
    });
  }
}

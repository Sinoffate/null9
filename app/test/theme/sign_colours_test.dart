import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/sign_colours.dart';

/// Ways to see colours, as Machado, Oliveira and Fernandes worked them out in 2009, for
/// people who lack one kind of cone. They work on light, not on the numbers of a colour.
const _sights = {
  'every colour': [
    [1.0, 0.0, 0.0],
    [0.0, 1.0, 0.0],
    [0.0, 0.0, 1.0],
  ],
  'no red': [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281, 0.099216],
    [-0.003882, -0.048116, 1.051998],
  ],
  'no green': [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501, 0.047413],
    [-0.011820, 0.042940, 0.968881],
  ],
  'no blue': [
    [1.255528, -0.076749, -0.178779],
    [-0.078411, 0.930809, 0.147602],
    [0.004733, 0.691367, 0.303900],
  ],
};

/// How much of each light someone gets from [colour], from 0 to 1.
List<double> _seen(Color colour, String sight) {
  double light(double part) => part <= 0.04045
      ? part / 12.92
      : pow((part + 0.055) / 1.055, 2.4).toDouble();
  final lights = [light(colour.r), light(colour.g), light(colour.b)];
  return [
    for (final row in _sights[sight]!)
      (row[0] * lights[0] + row[1] * lights[1] + row[2] * lights[2])
          .clamp(0, 1)
          .toDouble(),
  ];
}

/// L, a and b of CIELAB, under daylight.
(double, double, double) _lab(List<double> lights) {
  final [r, g, b] = lights;
  double bent(double t) =>
      t > 0.008856 ? pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  final x = bent((0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047);
  final y = bent(0.2126729 * r + 0.7151522 * g + 0.0721750 * b);
  final z = bent((0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883);
  return (116 * y - 16, 500 * (x - y), 200 * (y - z));
}

/// How different two colours look, by CIEDE2000. Under 1 nobody sees it, and from 10 on
/// it is plain at a glance.
double _apart((double, double, double) one, (double, double, double) other) {
  final (l1, plainA1, b1) = one;
  final (l2, plainA2, b2) = other;
  double rad(double degrees) => degrees * pi / 180;
  double chroma(double a, double b) => sqrt(a * a + b * b);
  double far(double c) => sqrt(pow(c, 7) / (pow(c, 7) + pow(25, 7)));
  final grown =
      1.5 - 0.5 * far((chroma(plainA1, b1) + chroma(plainA2, b2)) / 2);
  final a1 = plainA1 * grown, a2 = plainA2 * grown;
  final c1 = chroma(a1, b1), c2 = chroma(a2, b2);
  final h1 = atan2(b1, a1) * 180 / pi % 360;
  final h2 = atan2(b2, a2) * 180 / pi % 360;
  final isGrey = c1 * c2 == 0;
  final turn = isGrey ? 0.0 : (h2 - h1 + 180) % 360 - 180;
  final dL = l2 - l1, dC = c2 - c1;
  final dH = 2 * sqrt(c1 * c2) * sin(rad(turn / 2));
  final l = (l1 + l2) / 2, c = (c1 + c2) / 2;
  final h = isGrey
      ? h1 + h2
      : (h1 - h2).abs() <= 180
      ? (h1 + h2) / 2
      : (h1 + h2 + (h1 + h2 < 360 ? 360 : -360)) / 2;
  final t =
      1 -
      0.17 * cos(rad(h - 30)) +
      0.24 * cos(rad(2 * h)) +
      0.32 * cos(rad(3 * h + 6)) -
      0.20 * cos(rad(4 * h - 63));
  final sL = 1 + 0.015 * pow(l - 50, 2) / sqrt(20 + pow(l - 50, 2));
  final sC = 1 + 0.045 * c, sH = 1 + 0.015 * c * t;
  final bend =
      -sin(rad(60 * exp(-pow((h - 275) / 25, 2).toDouble()))) * 2 * far(c);
  return sqrt(
    pow(dL / sL, 2) +
        pow(dC / sC, 2) +
        pow(dH / sH, 2) +
        bend * (dC / sC) * (dH / sH),
  );
}

double _closest(Iterable<Color> colours, String sight) {
  final labs = [for (final colour in colours) _lab(_seen(colour, sight))];
  var closest = double.infinity;
  for (var i = 0; i < labs.length; i++) {
    for (var j = 0; j < i; j++) {
      closest = min(closest, _apart(labs[i], labs[j]));
    }
  }
  return closest;
}

void main() {
  test('measures as the paper about CIEDE2000 does', () {
    // Sharma, Wu and Dalal, 2005, table 1, pairs 1, 7, 17, 20 and 25.
    for (final (one, other, apart) in const [
      ((50.0, 2.6772, -79.7751), (50.0, 0.0, -82.7485), 2.0425),
      ((50.0, 0.0, 0.0), (50.0, -1.0, 2.0), 2.3669),
      ((50.0, 2.5, 0.0), (73.0, 25.0, -18.0), 27.1492),
      ((50.0, 2.5, 0.0), (58.0, 24.0, 15.0), 19.4535),
      ((60.2574, -34.0099, 36.2677), (60.4626, -34.1751, 39.4387), 1.2644),
    ]) {
      expect(_apart(one, other), closeTo(apart, 0.0001));
    }
  });

  /// Whom each set is for. Everyone else has to tell its signs apart too.
  const sets = {
    SignColours.blueOrange: ['every colour', 'no red', 'no green'],
    SignColours.tealPink: ['every colour', 'no blue'],
  };

  for (final MapEntry(key: set, value: sights) in sets.entries) {
    for (final sight in sights) {
      test('"${set.label}" keeps signs apart for eyes with $sight', () {
        for (final look in Look.readyMade) {
          final palette = Palette.of(look).withSigns(set);
          final list = palette.onSignGround;
          expect(
            _closest([
              palette.talking,
              palette.danger,
              palette.calm,
              palette.muted,
            ], sight),
            greaterThan(10),
            reason: '${look.name}, page',
          );
          expect(
            _closest([
              list.listTalking,
              list.listDanger,
              list.listCalm,
              list.listMuted,
            ], sight),
            greaterThan(10),
            reason: '${look.name}, list',
          );
        }
      });
    }
  }

  test('every sign can be read on every ready-made theme', () {
    for (final look in Look.readyMade) {
      for (final set in SignColours.values) {
        final palette = Palette.of(look).withSigns(set);
        for (final sign in [
          palette.talking,
          palette.danger,
          palette.trouble,
          // The theme's own one stands only on the other two.
          if (set != SignColours.theme) palette.calm,
        ]) {
          for (final back in [palette.main, palette.panel, palette.art]) {
            expect(contrast(sign, back), greaterThanOrEqualTo(4.5));
          }
        }
        for (final list in [palette, palette.onSignGround]) {
          for (final sign in [
            list.listTalking,
            list.listDanger,
            list.listCalm,
            list.listTrouble,
          ]) {
            for (final back in [list.list, list.bar]) {
              expect(contrast(sign, back), greaterThanOrEqualTo(4.5));
            }
          }
        }
        expect(
          contrast(palette.talkingFill, palette.onTalkingFill),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
  });

  test('only a list that is neither dark nor light needs a ground', () {
    expect(
      [
        for (final look in Look.readyMade)
          if (Palette.of(look)
              .withSigns(SignColours.blueOrange)
              .needsSignGround)
            look.name,
      ],
      ['Nostalgia'],
    );
    final usual = Palette.of(
      Look.readyMade.singleWhere((look) => look.name == 'Nostalgia'),
    );
    expect(usual.needsSignGround, isFalse);
    expect(usual.withSigns(SignColours.none).needsSignGround, isFalse);
  });

  test('without color, signs have the color of the text', () {
    final palette = Palette.of(Look.standard).withSigns(SignColours.none);
    expect(
      {
        palette.talking,
        palette.danger,
        palette.calm,
        palette.trouble,
        palette.talkingFill,
      },
      {palette.text},
    );
    expect(
      {
        palette.listTalking,
        palette.listDanger,
        palette.listCalm,
        palette.listTrouble,
      },
      {palette.listText},
    );
  });

  test('a set changes signs, and nothing else', () {
    final usual = Palette.of(Look.standard);
    final palette = usual.withSigns(SignColours.blueOrange);
    expect(usual.talking, usual.warning);
    expect(usual.listTalking, usual.listAccent);
    expect(usual.talkingFill, usual.accent);
    expect(
      [
        palette.look,
        palette.main,
        palette.text,
        palette.muted,
        palette.warning,
        palette.accent,
        palette.list,
        palette.listAccent,
        palette.leave,
      ],
      [
        usual.look,
        usual.main,
        usual.text,
        usual.muted,
        usual.warning,
        usual.accent,
        usual.list,
        usual.listAccent,
        usual.leave,
      ],
    );
  });

  test('goes along with the font, and is made only once', () {
    final usual = Palette.of(Look.standard);
    final palette = usual.withSigns(SignColours.tealPink);
    expect(usual.withSigns(SignColours.tealPink), same(palette));
    expect(palette.withSigns(SignColours.theme), same(usual));
    final both = palette.withFont('Some font');
    expect(both.font, 'Some font');
    expect(both.talking, palette.talking);
    expect(
      usual.withFont('Some font').withSigns(SignColours.tealPink),
      same(both),
    );
  });
}

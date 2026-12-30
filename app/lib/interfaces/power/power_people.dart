import 'package:flutter/widgets.dart';

import '../scene_people.dart';
import 'part.dart';

const ink = Color(0xFF1B1420), white = Color(0xFFFFFFFF);
const fold = Color(0xFF8D5A5C), lips = Color(0xFF7D1F34);

/// What people are drawn in, before anything scales it.
const figureBox = Size(240, 380);

enum Hair {
  bob(
    back: 'M120 14C74 12 54 44 56 88C56 112 48 132 54 152C70 158 84 152 92 142L148 142C156 152 170 158 186 152C192 132 184 112 184 88C186 44 166 12 120 14Z',
    front: 'M120 14C78 12 60 44 62 84C62 108 58 126 64 146C76 134 80 118 80 100C82 90 84 84 88 72C90 82 92 87 96 91C98 80 102 72 107 62C109 76 113 83 119 89C121 78 124 70 127 60C132 73 138 82 146 89C146 81 146 77 148 68C155 79 159 92 160 102C160 118 164 134 176 146C182 126 178 108 178 84C180 44 162 12 120 14Z',
  ),
  straight(
    back: 'M120 14C70 12 52 48 54 96C54 170 44 240 38 304C62 316 84 310 92 300L148 300C156 310 178 316 202 304C196 240 186 170 186 96C188 48 170 12 120 14Z',
    front: 'M120 14C76 12 60 44 62 86L58 168L66 172L78 166L80 76L92 74L94 80L106 75L108 81L120 76L132 81L134 75L146 80L148 74L160 76L162 166L174 172L182 168L178 86C180 44 164 12 120 14Z',
  ),
  wild(
    back: 'M72 60L66 112L78 128L162 128L174 112L168 60Z',
    front: 'M70 98C56 86 54 66 60 52L48 50C58 40 64 32 76 28L70 14C84 18 94 18 100 14L106 2C114 8 122 10 130 10L144 2C146 12 150 18 158 22L172 18C170 30 174 38 180 46L190 52C182 58 182 80 170 98L162 74L156 88L148 64L138 86L127 60L116 86L106 64L96 86L86 68L79 90Z',
  ),
  short(
    back: 'M72 60L68 120L172 120L168 60Z',
    front: 'M120 24C82 22 70 50 70 86L79 104L84 84L92 110L101 88L109 113L117 84C123 75 126 70 129 58C134 71 144 80 151 83L154 72L162 98L170 86C170 50 158 22 120 24Z',
  ),
  long(
    back: 'M120 12C68 10 50 48 56 92C58 116 40 130 46 156C52 178 38 196 44 222C50 244 40 258 46 284C70 294 88 282 96 262L144 262C152 282 170 294 194 284C200 258 190 244 196 222C202 196 188 178 194 156C200 130 182 116 184 92C190 48 172 10 120 12Z',
    front: 'M134 14C84 8 58 40 62 84C62 110 52 128 58 156C74 144 80 124 79 102C88 88 112 74 134 38C138 60 150 76 160 92C162 112 166 138 182 156C190 128 178 110 178 84C180 44 164 16 134 14Z',
  ),
  parted(
    back: 'M120 14C72 12 54 46 56 92C56 130 48 160 52 192C70 200 86 192 94 176L146 176C154 192 170 200 188 192C192 160 184 130 184 92C186 46 168 12 120 14Z',
    front: 'M112 14C76 14 60 44 62 86C62 116 56 140 60 172C74 156 80 130 80 100C84 86 92 76 100 56C104 74 116 84 134 90C130 78 130 68 132 58C140 72 152 84 160 92C160 124 166 154 180 172C184 140 178 116 178 86C180 44 160 14 112 14Z',
  );

  const Hair({required this.back, required this.front});

  /// Behind the head, and in front of the face.
  final String back, front;

  bool get hasStrands => this == straight || this == long;
}

enum Clothes { coat, jacket, scarf, suit, cardigan, hoodie }

/// How a made-up character looks. It says nothing about the person it stands for.
@immutable
class CharacterLook {
  const CharacterLook({
    required this.hair,
    required this.clothes,
    required this.hairColours,
    required this.eye,
    required this.skin,
    required this.skinShade,
    required this.cloth,
    required this.clothShade,
    this.hasGlasses = false,
  });

  /// Only from the [id], so that someone looks the same everywhere and nothing about them is
  /// guessed.
  factory CharacterLook.of(String id) {
    // Mixed, because ids that are nearly the same have numbers that are too.
    var left = steadyNumber(id) * 0x9E3779B1 >> 16 & 0x3FFFFFFF;
    int next(int most) {
      final one = left % most;
      left = left ~/ most;
      return one;
    }

    final hair = Hair.values[next(Hair.values.length)];
    final clothes = Clothes.values[next(Clothes.values.length)];
    final (hairColour, hairShade, hairShine, eye) = _hairs[next(_hairs.length)];
    final (skin, skinShade) = _skins[next(_skins.length)];
    final (cloth, clothShade) = _cloths[next(_cloths.length)];
    return CharacterLook(
      hair: hair,
      clothes: clothes,
      hairColours: (hairColour, hairShade, hairShine),
      eye: eye,
      skin: skin,
      skinShade: skinShade,
      cloth: cloth,
      clothShade: clothShade,
      hasGlasses: next(4) == 0,
    );
  }

  /// This person's own, in the glass of the window.
  static const reflection = CharacterLook(
    hair: Hair.parted,
    clothes: Clothes.coat,
    hairColours: (Color(0xFF6B7F8F), Color(0xFF4B5C6C), Color(0xFFC9DBE2)),
    eye: Color(0xFF5B8A92),
    skin: Color(0xFFDFE9EC),
    skinShade: Color(0xFFAABFC8),
    cloth: Color(0xFF7C8D99),
    clothShade: Color(0xFF5C6C78),
  );

  static const _hairs = [
    (
      Color(0xFFC2603F),
      Color(0xFF8A3A30),
      Color(0xFFF0A06C),
      Color(0xFFC4682E),
    ),
    (
      Color(0xFF4A3350),
      Color(0xFF2C1D34),
      Color(0xFFD182A8),
      Color(0xFFB0467C),
    ),
    (
      Color(0xFF5A7399),
      Color(0xFF374A70),
      Color(0xFFA9C6E6),
      Color(0xFF3E6FAE),
    ),
    (
      Color(0xFF8B9A5C),
      Color(0xFF5B683F),
      Color(0xFFCDDB92),
      Color(0xFF7C8A2C),
    ),
    (
      Color(0xFFA58FC4),
      Color(0xFF73609A),
      Color(0xFFE0D2F4),
      Color(0xFF7A52B8),
    ),
    (
      Color(0xFF3A3236),
      Color(0xFF231D22),
      Color(0xFF8A7C86),
      Color(0xFF6B4630),
    ),
    (
      Color(0xFFD9B66A),
      Color(0xFFA47C3E),
      Color(0xFFFBE9B4),
      Color(0xFF3F8A7A),
    ),
  ];
  static const _skins = [
    (Color(0xFFF8DFD0), Color(0xFFD6A6A8)),
    (Color(0xFFE3B596), Color(0xFFB27D6C)),
    (Color(0xFFB98262), Color(0xFF8A5748)),
    (Color(0xFF8A5A44), Color(0xFF633B34)),
  ];
  static const _cloths = [
    (Color(0xFF5B5148), Color(0xFF3C3431)),
    (Color(0xFF2F2A3A), Color(0xFF1E1A28)),
    (Color(0xFF3A4358), Color(0xFF262C3E)),
    (Color(0xFF646A50), Color(0xFF454A38)),
    (Color(0xFFD9CDBD), Color(0xFFA99A92)),
  ];

  final Hair hair;
  final Clothes clothes;

  /// The hair, its shadow and its shine.
  final (Color, Color, Color) hairColours;
  final Color eye;
  final Color skin, skinShade;
  final Color cloth, clothShade;
  final bool hasGlasses;

  Object get _all => (
    hair,
    clothes,
    hairColours,
    eye,
    skin,
    skinShade,
    cloth,
    clothShade,
    hasGlasses,
  );

  @override
  bool operator ==(Object other) =>
      other is CharacterLook && other._all == _all;

  @override
  int get hashCode => _all.hashCode;
}

/// Someone from the waist up, without a mouth and with open eyes.
List<Part> characterParts(CharacterLook c) {
  final (hair, hairShade, hairShine) = c.hairColours;
  final hasHood = c.clothes == Clothes.hoodie;
  return [
    if (hasHood) ...[
      Part(_hood, fill: c.cloth, line: ink, width: 2.5),
      Part(
        'M120 16C74 14 60 54 62 102C64 130 78 148 92 158L148 158C162 148 176 130 178 102C180 54 166 14 120 16Z',
        fill: const Color(0xFF2B2D24),
        line: ink,
        width: 2,
      ),
      Part(
        'M150 6C186 20 196 60 194 106C190 142 172 164 156 176L150 170C176 140 190 60 150 6Z',
        fill: c.clothShade,
      ),
    ] else
      Part(c.hair.back, fill: hairShade, line: ink, width: 2.5),
    if (c.hair.hasStrands && !hasHood)
      Part(
        'M62 130C60 190 52 250 50 296M178 130C182 190 188 250 190 292M72 170C70 220 66 260 66 300M168 170C172 220 174 260 174 300',
        line: ink,
        width: 1.3,
      ),
    Part(
      'M103 128L102 170Q120 186 138 170L137 128Z',
      fill: c.skin,
      line: ink,
      width: 2,
    ),
    Part(
      'M103 134Q120 160 137 134L137 156Q122 168 103 148Z',
      fill: c.skinShade,
    ),
    ..._coat(c),
    ..._clothes(c),
    if (c.hair.hasStrands && !hasHood) ...[
      Part(_strand, fill: hair, line: ink, width: 2),
      Part.mirrored(_strand, fill: hairShade, line: ink, width: 2),
    ],
    Part(_ear, fill: c.skin, line: ink, width: 2),
    Part.mirrored(_ear, fill: c.skinShade, line: ink, width: 2),
    Part(
      'M75 72C74 100 79 116 94 130Q112 145 120 146Q128 145 146 130C161 116 166 100 165 72C160 40 80 40 75 72Z',
      fill: c.skin,
      line: ink,
      width: 2.5,
    ),
    Part(
      'M165 72C166 100 161 116 146 130Q128 145 120 146C138 130 150 112 152 78Z',
      fill: c.skinShade,
    ),
    Part(
      'M76 70C76 84 78 92 80 98C90 88 98 84 104 80C112 90 118 94 124 90C130 86 136 90 146 96C152 92 160 96 164 92L165 70C150 50 90 50 76 70Z',
      fill: c.skinShade,
    ),
    Part(
      'M85 94Q89 81 101 81Q111 82 112 92Q111 105 100 106Q88 105 85 94Z',
      fill: white,
    ),
    Part.oval(99.5, 94, 9, 11.5, fill: c.eye, line: ink, width: 1.2),
    Part(
      'M90.5 92C91 84 95 82.5 99.5 82.5C104 82.5 108 84 108.5 92C104 96 95 96 90.5 92Z',
      fill: ink,
    ),
    Part.oval(99.5, 95, 3.6, 5.5, fill: ink),
    Part.oval(99.5, 101, 5, 2.6, fill: const Color(0x66FFFFFF)),
    Part.oval(96.1, 88, 2.9, 3.5, fill: white),
    Part.oval(103.1, 99, 1.5, 1.8, fill: white),
    Part(
      'M82 95Q87 77 102 77Q112 78 115 90L111 89Q108 84 101 83.5Q91 84 87 93L81 97Z',
      fill: ink,
    ),
    Part('M91 106.5Q99 109 107 105.5', line: ink, width: 1.4),
    Part('M88 74.5Q99 70 111 75', line: fold, width: 1.2),
    Part.mirrored(
      'M85 94Q89 81 101 81Q111 82 112 92Q111 105 100 106Q88 105 85 94Z',
      fill: white,
    ),
    Part.oval(140.5, 94, 9, 11.5, fill: c.eye, line: ink, width: 1.2),
    Part.mirrored(
      'M90.5 92C91 84 95 82.5 99.5 82.5C104 82.5 108 84 108.5 92C104 96 95 96 90.5 92Z',
      fill: ink,
    ),
    Part.oval(140.5, 95, 3.6, 5.5, fill: ink),
    Part.oval(140.5, 101, 5, 2.6, fill: const Color(0x66FFFFFF)),
    Part.oval(137.1, 88, 2.9, 3.5, fill: white),
    Part.oval(144.1, 99, 1.5, 1.8, fill: white),
    Part.mirrored(
      'M82 95Q87 77 102 77Q112 78 115 90L111 89Q108 84 101 83.5Q91 84 87 93L81 97Z',
      fill: ink,
    ),
    Part.mirrored('M91 106.5Q99 109 107 105.5', line: ink, width: 1.4),
    Part.mirrored('M88 74.5Q99 70 111 75', line: fold, width: 1.2),

    Part('M120 110L116.5 118L121 118.5', line: fold, width: 1.6),
    Part(c.hair.front, fill: hair, line: ink, width: 2.5),
    Part(
      'M154 24C170 40 178 60 178 86C176 78 172 72 166 66C166 50 162 38 154 24Z',
      fill: hairShade,
    ),
    Part(
      'M74 58L86 45L88 54L101 41L104 51L118 39L122 49L137 42L140 51L152 47L148 57L138 54L133 59L120 52L113 59L103 54L97 62L87 57L80 66Z',
      fill: hairShine,
    ),
    Part(
      'M104 20Q94 32 90 44M124 20Q126 30 124 38M140 24Q148 32 150 42',
      line: hairShade,
      width: 1.6,
    ),
    Part(_brow, line: ink, width: 2.6),
    Part.mirrored(_brow, line: ink, width: 2.6),
    if (c.hasGlasses) ...[
      Part(_glass, fill: const Color(0x30DFF0FF), line: ink, width: 2.6),
      Part.mirrored(
        _glass,
        fill: const Color(0x30DFF0FF),
        line: ink,
        width: 2.6,
      ),
      Part(
        'M115 89Q120 86 125 89M80 88L70 86M160 88L170 86',
        line: ink,
        width: 2.6,
      ),
      Part('M88 106L104 85L109 85L93 108Z', fill: const Color(0x70FFFFFF)),
      Part('M130 106L146 85L149 85L133 108Z', fill: const Color(0x70FFFFFF)),
    ],
  ];
}

/// Of someone who does not talk.
final closedMouth = Part('M113 128.5Q120 127.5 127 128.5', line: ink, width: 2);
final openMouth = Part(
  'M110 125Q120 122 130 125Q128 136 120 136.5Q112 136 110 125Z',
  fill: lips,
  line: ink,
  width: 2,
);

/// Closed eyes, over the open ones. Only what is below the hair of most.
List<Part> lidParts(CharacterLook c) => [
  for (final (index, part) in [Part.new, Part.mirrored].indexed) ...[
    part(
      'M84 82L114 82L113 106Q99 112 85 104Z',
      fill: index == 0 ? c.skin : c.skinShade,
    ),
    part('M84 97Q99 107 113 97', line: ink, width: 3),
  ],
];

/// The outline of someone, for their shadow.
Path shadowOf(CharacterLook c) => Path.combine(
  PathOperation.union,
  Part(c.clothes == Clothes.hoodie ? _hood : c.hair.back).path,
  Part(
    'M98 120H142V150H140C156 170 186 172 196 196C206 226 210 300 213 380L27 380C30 300 34 226 44 196C54 172 84 170 98 150Z',
  ).path,
);

const _hood =
    'M120 0C58 -2 42 50 46 106C50 142 68 164 84 176L156 176C172 164 190 142 194 106C198 50 182 -2 120 0Z';
const _strand = 'M60 150C54 200 48 240 52 270C66 262 74 220 78 160Z';
const _ear = 'M77 86C67 80 64 96 70 106C73 111 77 109 80 106Z';
const _brow = 'M86 68Q98 62 110 68';
const _glass =
    'M80 86Q80 82 84 82L111 82Q115 82 115 86L113 104Q111 111 104 111L92 111Q84 111 82 104Z';

List<Part> _coat(CharacterLook c) => [
  Part(
    'M100 158C84 170 54 172 44 196C34 226 30 300 27 380L213 380C210 300 206 226 196 196C186 172 156 170 140 158Q120 184 100 158Z',
    fill: c.cloth,
    line: ink,
    width: 2.5,
  ),
  Part(
    'M196 196C206 226 210 300 213 380L172 380C180 320 176 262 184 214Z',
    fill: c.clothShade,
  ),
  Part(
    'M44 196C40 210 37 230 35 252C46 236 54 220 58 204Z',
    fill: c.clothShade,
  ),
  Part('M66 250C61 300 61 340 63 380', line: ink, width: 2),
  Part.mirrored('M66 250C61 300 61 340 63 380', line: ink, width: 2),
];

List<Part> _clothes(CharacterLook c) => switch (c.clothes) {
  Clothes.coat => const [],
  Clothes.jacket => [
    Part(
      'M102 158L92 380L148 380L138 158Q120 182 102 158Z',
      fill: const Color(0xFFE9E0D6),
      line: ink,
      width: 2,
    ),
    Part('M126 178L130 380L148 380L138 158Z', fill: const Color(0xFFC2B3B4)),
    Part('M100 158L76 178L92 236L108 178Z', fill: c.cloth, line: ink, width: 2),
    Part.mirrored(
      'M100 158L76 178L92 236L108 178Z',
      fill: c.clothShade,
      line: ink,
      width: 2,
    ),
    Part(
      'M84 158C82 184 100 196 120 196C140 196 158 184 156 158',
      line: ink,
      width: 13,
    ),
    Part(
      'M84 158C82 184 100 196 120 196C140 196 158 184 156 158',
      line: const Color(0xFFD9D4CA),
      width: 8,
    ),
    Part.oval(
      82,
      162,
      13,
      18,
      fill: const Color(0xFFD9D4CA),
      line: ink,
      width: 2.5,
    ),
    Part.oval(
      80,
      162,
      7,
      11,
      fill: const Color(0xFFC2272D),
      line: ink,
      width: 1.5,
    ),
    Part.oval(
      158,
      162,
      13,
      18,
      fill: const Color(0xFFB3ABA8),
      line: ink,
      width: 2.5,
    ),
    Part.oval(
      160,
      162,
      7,
      11,
      fill: const Color(0xFF8F1A24),
      line: ink,
      width: 1.5,
    ),
  ],
  Clothes.scarf => [
    Part(
      'M90 152C84 168 88 188 100 196L140 196C152 188 156 168 150 152Q120 172 90 152Z',
      fill: const Color(0xFFA3223A),
      line: ink,
      width: 2.5,
    ),
    Part(
      'M126 164C140 160 146 156 150 152C156 168 152 188 140 196L122 196Z',
      fill: const Color(0xFF6F1430),
    ),
    Part(
      'M96 172Q120 186 146 170M100 184Q120 194 140 184',
      line: const Color(0xFF4E0D22),
      width: 2,
    ),
    Part(
      'M108 194L98 290L122 296L128 196Z',
      fill: const Color(0xFFA3223A),
      line: ink,
      width: 2.5,
    ),
    Part('M118 196L112 293L122 296L128 196Z', fill: const Color(0xFF6F1430)),
    Part('M132 200L136 380', line: ink, width: 2),
    Part.oval(
      146,
      240,
      4,
      4,
      fill: const Color(0xFFC9A96A),
      line: ink,
      width: 1.5,
    ),
    Part.oval(
      147,
      290,
      4,
      4,
      fill: const Color(0xFFC9A96A),
      line: ink,
      width: 1.5,
    ),
    Part.oval(
      148,
      340,
      4,
      4,
      fill: const Color(0xFFC9A96A),
      line: ink,
      width: 1.5,
    ),
  ],
  Clothes.suit => [
    Part(
      'M100 156L96 200L120 268L144 200L140 156Q120 178 100 156Z',
      fill: const Color(0xFFF1ECEE),
      line: ink,
      width: 2,
    ),
    Part('M126 176L144 170L144 200L122 262Z', fill: const Color(0xFFC4BCCB)),
    Part(
      'M114 182L126 182L129 194L125 256L120 264L115 256L111 194Z',
      fill: const Color(0xFF7D1F34),
      line: ink,
      width: 2,
    ),
    Part(
      'M100 154L88 164L104 190L118 176Z',
      fill: const Color(0xFFF1ECEE),
      line: ink,
      width: 2,
    ),
    Part.mirrored(
      'M100 154L88 164L104 190L118 176Z',
      fill: const Color(0xFFD8D0DC),
      line: ink,
      width: 2,
    ),
    Part(
      'M90 162L72 180L76 212L90 216L120 270L120 290L88 228L66 222',
      fill: c.cloth,
      line: ink,
      width: 2,
    ),
    Part.mirrored(
      'M90 162L72 180L76 212L90 216L120 270L120 290L88 228L66 222',
      fill: c.clothShade,
      line: ink,
      width: 2,
    ),
    Part('M120 284L121 380', line: ink, width: 2),
  ],
  Clothes.hoodie => [
    Part(
      'M84 156C80 180 102 198 120 198C138 198 160 180 156 156Q120 190 84 156Z',
      fill: c.clothShade,
      line: ink,
      width: 2.5,
    ),
    Part(
      'M104 192C102 216 106 232 103 252',
      line: const Color(0xFFD8D6C4),
      width: 4,
    ),
    Part(
      'M137 192C139 212 134 224 137 240',
      line: const Color(0xFFD8D6C4),
      width: 4,
    ),
    Part(
      'M82 318L158 318L172 380L68 380Z',
      fill: c.clothShade,
      line: ink,
      width: 2,
    ),
  ],
  Clothes.cardigan => [
    Part(
      'M102 158L94 250L120 330L146 250L138 158Q120 182 102 158Z',
      fill: const Color(0xFF4A3C5E),
      line: ink,
      width: 2,
    ),
    Part('M126 178L138 160L146 250L122 324Z', fill: const Color(0xFF322843)),
    Part('M102 158L78 176L92 250L120 332L120 380', line: ink, width: 2.5),
    Part.mirrored(
      'M102 158L78 176L92 250L120 332L120 380',
      line: ink,
      width: 2.5,
    ),
    Part('M104 150Q120 162 136 150L136 157Q120 169 104 157Z', fill: ink),
    Part.oval(
      120,
      166,
      4.5,
      5,
      fill: const Color(0xFFD8B45A),
      line: ink,
      width: 1.5,
    ),
  ],
};

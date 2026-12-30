import 'package:flutter/widgets.dart';

import 'game_colours.dart';

/// A small picture made of squares: one letter for each, and a dot for none.
@immutable
class PixelArt {
  const PixelArt(this.rows, this.colours);

  final List<String> rows;
  final Map<String, Color> colours;

  int get width => rows.first.length;
  int get height => rows.length;

  static const _body = [
    '...SSSSS....',
    '..BBBBBBB...',
    '.BBBBBBBBB..',
    'SBBWWBBBBBS.',
    'SBBWWBBBBBS.',
    '..BBBBBBB...',
    '..DDD.DDD...',
    '..DDD.DDD...',
    '.OOO..OOO...',
  ];

  /// Each has the six rows above [_body]. People can share a colour, so the shape differs too.
  static const _heads = [
    // To the shoulders.
    [
      '...HHHHHH...',
      '..HHHHHHHH..',
      '..HHHHHHHH..',
      '..SSSSSHHH..',
      '..SESSESHH..',
      '..SSSSSSHH..',
    ],
    // Short.
    [
      '............',
      '...HHHHHH...',
      '..HHHHHHHH..',
      '..SSSSSSHH..',
      '..SESSESS...',
      '..SSSSSSS...',
    ],
    // On end.
    [
      '..H.HH.H.H..',
      '..HHHHHHHH..',
      '..HHHHHHHH..',
      '..SSSSSSSH..',
      '..SESSESS...',
      '..SSSSSSS...',
    ],
    // In a tail.
    [
      '...HHHHH....',
      '..HHHHHHHHH.',
      '..HHHHHHHHHH',
      '..SSSSSSH.HH',
      '..SESSESS.HH',
      '..SSSSSSS..H',
    ],
    // Under a hat, which has the colour of the clothes.
    [
      '....DDDD....',
      '...DDDDDD...',
      '.DDDDDDDDDD.',
      '..HSSSSSHH..',
      '..SESSESSH..',
      '..SSSSSSS...',
    ],
  ];

  /// Someone in the party. The same person always looks the same.
  factory PixelArt.hero(String userId) {
    // The hash of a String is not the same in every version of Dart.
    var sum = 7;
    for (final unit in userId.codeUnits) {
      sum = (sum * 31 + unit) & 0xFFFFFF;
    }
    T pick<T>(List<T> all, int part) => all[(sum ~/ part) % all.length];
    final clothes = pick(GameColours.clothes, 1);
    return PixelArt(
      [...pick(_heads, 173), ..._body],
      {
        'H': pick(GameColours.hair, 11),
        'S': pick(GameColours.skin, 47),
        'E': GameColours.night,
        'B': clothes,
        'W': GameColours.frame,
        'D': Color.lerp(const Color(0xFF000000), clothes, 0.55)!,
        'O': GameColours.boots,
      },
    );
  }

  /// The monster made of unread messages.
  static const backlog = PixelArt(
    [
      '..WWWWWWWWWW....',
      '..WLLLLLLLLWW...',
      '..WWWWWWWWWWW...',
      '.WWEEWWWWEEWWW..',
      '.WWEKWWWWEKWWW..',
      '.WWWWWWWWWWWWGG.',
      '.WMMMMMMMMMMWGG.',
      '.WMTMTMTMTMMWGG.',
      '.WMMMMMMMMMMWGG.',
      '.WMTTMTMTMTMWGG.',
      '.WWWWWWWWWWWWGG.',
      '..WLLLLLLLLLWG..',
      '..WWWWWWWWWWWG..',
      '..WLLLLLLWWWWG..',
      '..AAA....AAA....',
    ],
    {
      'W': Color(0xFFEFE6D0),
      'L': Color(0xFF8F86A8),
      'G': Color(0xFFB9AB95),
      'E': Color(0xFFFF6B5E),
      'K': GameColours.night,
      'M': Color(0xFF4A1430),
      'T': Color(0xFFFFFFFF),
      'A': Color(0xFFB9AB95),
    },
  );

  /// Stands there once everything is read.
  static const chest = PixelArt(
    [
      '..CCCCCCCCCC..',
      '.CCCCCCCCCCCC.',
      '.CCCCCYYCCCCC.',
      '.KKKKKYYKKKKK.',
      '.CCCCCCCCCCCC.',
      '.CCCCCCCCCCCC.',
      '.CCCCCCCCCCCC.',
      '.KKKKKKKKKKKK.',
    ],
    {'C': Color(0xFFB5652F), 'K': Color(0xFF4A2413), 'Y': GameColours.gold},
  );

  void paint(Canvas canvas, Size size) {
    final dot = size.width / width;
    final paint = Paint()..isAntiAlias = false;
    for (final (y, row) in rows.indexed) {
      // Squares of one colour in a row are drawn as one.
      for (var x = 0; x < row.length;) {
        var end = x + 1;
        while (end < row.length && row[end] == row[x]) {
          end++;
        }
        if (colours[row[x]] case final colour?) {
          canvas.drawRect(
            Rect.fromLTRB(x * dot, y * dot, end * dot, (y + 1) * dot),
            paint..color = colour,
          );
        }
        x = end;
      }
    }
  }
}

/// Shows [art] with squares of [dot] pixels. It says nothing to a screen reader.
class PixelPicture extends StatelessWidget {
  const PixelPicture(this.art, {super.key, required this.dot});

  final PixelArt art;
  final double dot;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size(art.width * dot, art.height * dot),
      painter: _ArtPainter(art),
    ),
  );
}

class _ArtPainter extends CustomPainter {
  const _ArtPainter(this.art);

  final PixelArt art;

  @override
  void paint(Canvas canvas, Size size) => art.paint(canvas, size);

  @override
  bool shouldRepaint(_ArtPainter old) => old.art != art;
}

import 'dart:math';

import 'package:flutter/widgets.dart';

import 'grim_colours.dart';

final _parts = RegExp(r'([MLHVCQAZ])|(-?\d*\.?\d+)|[\s,]+|(.)');

/// How many numbers follow each letter.
const _counts = {'M': 2, 'L': 2, 'H': 1, 'V': 1, 'C': 6, 'Q': 4, 'A': 7};

/// Reads the shape of an SVG path that uses only capital letters.
Path readPath(String text) {
  final path = Path();
  var at = Offset.zero, start = Offset.zero;
  void step(String letter, List<double> n) {
    final end = switch (letter) {
      'H' => Offset(n[0], at.dy),
      'V' => Offset(at.dx, n[0]),
      _ => Offset(n[n.length - 2], n.last),
    };
    switch (letter) {
      case 'M':
        path.moveTo(end.dx, end.dy);
        start = end;
      case 'L' || 'H' || 'V':
        path.lineTo(end.dx, end.dy);
      case 'C':
        path.cubicTo(n[0], n[1], n[2], n[3], end.dx, end.dy);
      case 'Q':
        path.quadraticBezierTo(n[0], n[1], end.dx, end.dy);
      case 'A':
        path.arcToPoint(
          end,
          radius: Radius.elliptical(n[0], n[1]),
          rotation: n[2],
          largeArc: n[3] == 1,
          clockwise: n[4] == 1,
        );
    }
    at = end;
  }

  var letter = '';
  final numbers = <double>[];
  for (final match in _parts.allMatches(text)) {
    if (match[3] case final wrong?) {
      throw FormatException('Not a part of a path: $wrong', text, match.start);
    }
    if (match[1] case final next?) {
      if (next == 'Z') {
        path.close();
        at = start;
      }
      letter = next;
    } else if (match[2] case final number?) {
      numbers.add(double.parse(number));
      if (numbers.length < (_counts[letter] ?? 0)) continue;
      step(letter, numbers);
      numbers.clear();
      // More numbers after a first point draw lines from it.
      if (letter == 'M') letter = 'L';
    }
  }
  return path;
}

/// One shape of a [Drawing].
class Shape {
  const Shape(this.path, this.colour, [this.width]);

  final String path;

  /// Null for the colour that the drawing is asked for in.
  final Color? colour;

  /// Of a line. Null for a filled shape.
  final double? width;

  static final _read = <String, Path>{};
  Path get _path => _read[path] ??= readPath(path);
}

/// A small picture, made of shapes in a box of [size].
class Drawing {
  const Drawing(this.size, this.shapes);

  final Size size;
  final List<Shape> shapes;

  void paint(Canvas canvas, Color colour) {
    final paint = Paint();
    for (final shape in shapes) {
      paint
        ..color = shape.colour ?? colour
        ..style = shape.width == null
            ? PaintingStyle.fill
            : PaintingStyle.stroke
        ..strokeWidth = shape.width ?? 0;
      canvas.drawPath(shape._path, paint);
    }
  }

  /// In [rect], whose shape should be that of [size].
  void paintIn(Canvas canvas, Rect rect, Color colour) {
    canvas
      ..save()
      ..translate(rect.left, rect.top)
      ..scale(rect.width / size.width, rect.height / size.height);
    paint(canvas, colour);
    canvas.restore();
  }
}

const _dark = GrimColours.soot;

const skull = Drawing(Size(40, 44), [
  Shape(
    'M20 1C9 1 2 9 2 19C2 25 4 28 7 31L8 36L12 37L13 43H27L28 37L32 36L33 31'
    'C36 28 38 25 38 19C38 9 31 1 20 1Z',
    null,
  ),
  Shape(
    'M6 20C7 15 15 15 17 19C18 24 15 28 11 28C7 28 5 25 6 20ZM34 20C33 15 25 15 '
    '23 19C22 24 25 28 29 28C33 28 35 25 34 20ZM20 26L23 33H17Z',
    _dark,
  ),
  Shape('M16.5 37V43M20 36V43M23.5 37V43M25 2L22 8L26 11', _dark, 1.4),
]);

const bone = Drawing(Size(24, 110), [
  Shape(
    'M8 12H16V98H8ZM0 10A7 7 0 1 1 14 10A7 7 0 1 1 0 10ZM10 10A7 7 0 1 1 24 10'
    'A7 7 0 1 1 10 10ZM0 100A7 7 0 1 1 14 100A7 7 0 1 1 0 100ZM10 100A7 7 0 1 1 '
    '24 100A7 7 0 1 1 10 100Z',
    null,
  ),
]);

/// The hood of someone in the choir, in the colour of their picture.
const hood = Drawing(Size(92, 112), [
  Shape('M46 2C18 2 8 34 4 112H88C84 34 74 2 46 2Z', null),
  Shape(
    'M46 12C26 12 20 34 20 60C20 84 30 98 46 98C62 98 72 84 72 60C72 34 66 12 '
    '46 12Z',
    _dark,
  ),
]);
const jaw = Drawing(Size(92, 112), [
  Shape('M33 66H59L56 80H36Z', Color(0xFFC9B78C)),
  Shape('M39 67V79M46 67V79M53 67V79', _dark, 1.5),
]);
const face = Drawing(Size(92, 112), [
  Shape(
    'M46 20C34 20 27 29 27 40C27 48 30 52 33 55L34 64H58L59 55C62 52 65 48 65 '
    '40C65 29 58 20 46 20Z',
    Color(0xFFE2D4AE),
  ),
  Shape(
    'M31 41C32 36 41 36 43 40C43 46 40 49 37 49C33 49 31 46 31 41ZM61 41C60 36 '
    '51 36 49 40C49 46 52 49 55 49C59 49 61 46 61 41ZM46 48L49 55H43Z',
    _dark,
  ),
  Shape(
    'M34.5 43A3 3 0 1 1 40.5 43A3 3 0 1 1 34.5 43ZM51.5 43A3 3 0 1 1 57.5 43A3 '
    '3 0 1 1 51.5 43Z',
    GrimColours.ember,
  ),
]);

const crow = Drawing(Size(112, 66), [
  Shape(
    'M2 8C22 4 38 14 50 28C60 10 82 0 108 6C98 10 100 16 90 18C92 24 82 26 80 '
    '30C76 38 72 42 68 44L88 50L66 52C54 60 42 54 38 44C28 38 18 32 20 26C12 24 '
    '14 18 8 16Z',
    _dark,
  ),
  Shape(
    'M2 8C22 4 38 14 50 28C60 10 82 0 108 6C98 10 100 16 90 18C92 24 82 26 80 '
    '30C76 38 72 42 68 44L88 50L66 52C54 60 42 54 38 44C28 38 18 32 20 26C12 24 '
    '14 18 8 16Z',
    Color(0xFFA08C62),
    2,
  ),
  Shape('M88 50L70 46V53Z', Color(0xFFC8953C)),
  Shape(
    'M61.5 46A2.5 2.5 0 1 1 66.5 46A2.5 2.5 0 1 1 61.5 46Z',
    GrimColours.ember,
  ),
]);

const eyes = Drawing(Size(64, 26), [
  Shape(
    'M1 13Q14 -5 28 13Q14 27 1 13ZM36 13Q50 -5 63 13Q50 27 36 13Z',
    Color(0xFFFFD23F),
  ),
  Shape('M14 5V20M50 5V20', GrimColours.black, 5),
]);

const lantern = Drawing(Size(58, 118), [
  Shape('M29 0V66M29 60L12 82M29 60L46 82', Color(0xFFC8953C), 3),
  Shape('M10 82H48L42 108H16Z', GrimColours.brass),
  Shape('M10 82H48L42 108H16Z', GrimColours.black, 3),
  Shape('M18 90H40M20 98H38', Color(0xFFFF8A2A), 4),
]);

/// Scales, quill, hooded duck, stamp and cannon, on their belt.
const sendingMachine = Drawing(Size(564, 66), [
  Shape('M10 52H554', GrimColours.black, 16),
  Shape('M10 52H554', GrimColours.brass, 10),
  Shape(
    'M50 60V8M24 16H76M24 16L14 38H34ZM76 16L66 38H86Z',
    Color(0xFFE2B85A),
    4,
  ),
  Shape(
    'M146 60L160 28C164 10 186 2 196 4C192 24 180 38 164 40Z',
    GrimColours.bone,
  ),
  Shape('M146 60L184 14', Color(0xFF3A0D0C), 2),
  Shape('M134 44H158V62H134Z', Color(0xFF7C100E)),
  Shape(
    'M252 60C246 44 256 34 266 32C262 8 282 0 294 6C306 12 306 26 302 32C318 '
    '38 320 52 316 60Z',
    Color(0xFF12090B),
  ),
  Shape(
    'M252 60C246 44 256 34 266 32C262 8 282 0 294 6C306 12 306 26 302 32C318 '
    '38 320 52 316 60Z',
    Color(0xFFC8953C),
    2,
  ),
  Shape(
    'M272 28C270 14 284 8 292 14C298 20 296 30 288 32C280 34 274 34 272 28Z',
    Color(0xFFFFD23F),
  ),
  Shape('M290 20L308 24L291 29Z', Color(0xFFE8772F)),
  Shape('M282.5 19A2.5 2.5 0 1 1 287.5 19A2.5 2.5 0 1 1 282.5 19Z', _dark),
  Shape('M276 40V56M269 46H283', Color(0xFFE2B85A), 3),
  Shape('M386 4H412V26H386Z', GrimColours.rust),
  Shape('M394 0H404V30H394Z', Color(0xFFC8953C)),
  Shape('M378 26H420V38H378Z', Color(0xFFE2B85A)),
  Shape('M464 32L544 9L551 34L471 57Z', GrimColours.black),
  Shape(
    'M464 32L544 9L551 34L471 57ZM481 27L488 52M521 16L528 41',
    Color(0xFFC8953C),
    3,
  ),
  Shape('M476 50A14 14 0 1 1 504 50A14 14 0 1 1 476 50Z', GrimColours.brass),
  Shape(
    'M476 50A14 14 0 1 1 504 50A14 14 0 1 1 476 50ZM490 36V64M476 50H504',
    GrimColours.black,
    3,
  ),
]);

/// Someone who talks has this beside their name, so that it takes no colour to see it.
const wave = Drawing(Size(16, 16), [
  Shape('M2 6V10M6 3V13M10 5V11M14 2V14', null, 2),
]);

/// What fuses and their sockets are marked with, in the order of `FuseSign`.
const fuseSigns = [
  (
    Drawing(Size(34, 34), [
      Shape('M22 3A15 15 0 1 0 31 22A12 12 0 0 1 22 3Z', null),
    ]),
    Color(0xFFCF9A35),
  ),
  (
    Drawing(Size(34, 34), [
      Shape('M1 17Q17 0 33 17Q17 34 1 17Z', null),
      Shape('M11 17A6 6 0 1 0 23 17A6 6 0 1 0 11 17Z', _dark),
    ]),
    Color(0xFFD8452C),
  ),
  (
    Drawing(Size(34, 34), [
      Shape('M17 1L22 22H28V26H20V33H14V26H6V22H12Z', null),
    ]),
    Color(0xFF8FB0D0),
  ),
  (
    Drawing(Size(34, 34), [Shape('M7 33V14A10 10 0 0 1 27 14V33Z', null)]),
    Color(0xFF6FA07C),
  ),
];

const rat = Drawing(Size(80, 80), [
  Shape('M12 80C8 48 24 26 40 26C56 26 72 48 68 80Z', Color(0xFF6B5D50)),
  Shape(
    'M7 26A13 13 0 1 0 33 26A13 13 0 1 0 7 26ZM47 26A13 13 0 1 0 73 26A13 13 0 1 0 47 26Z',
    Color(0xFF6B5D50),
  ),
  Shape(
    'M13 26A7 7 0 1 0 27 26A7 7 0 1 0 13 26ZM53 26A7 7 0 1 0 67 26A7 7 0 1 0 53 26Z',
    Color(0xFFB07A72),
  ),
  Shape(
    'M26 42A5 5 0 1 0 36 42A5 5 0 1 0 26 42ZM44 42A5 5 0 1 0 54 42A5 5 0 1 0 44 42Z',
    GrimColours.ember,
  ),
  Shape('M40 52L46 58H34Z', _dark),
  Shape('M36 60H44V70H36Z', GrimColours.bone),
  Shape(
    'M40 60V70M30 56L10 52M30 60L10 64M50 56L70 52M50 60L70 64',
    _dark,
    1.5,
  ),
]);

const duck = Drawing(Size(80, 80), [
  Shape('M10 80C6 34 24 10 42 10C62 10 74 40 70 80Z', Color(0xFF0B0708)),
  Shape('M10 80C6 34 24 10 42 10C62 10 74 40 70 80Z', Color(0xFFC8953C), 2),
  Shape('M22 42A20 20 0 1 0 62 42A20 20 0 1 0 22 42Z', Color(0xFFE0B52F)),
  Shape(
    'M32.5 37A3.5 3.5 0 1 0 39.5 37A3.5 3.5 0 1 0 32.5 37ZM46.5 37A3.5 3.5 0 1 0 53.5 37A3.5 3.5 0 1 0 46.5 37Z',
    _dark,
  ),
  Shape('M30 46H56L43 58Z', Color(0xFFD86A24)),
]);

/// A toothed wheel around [centre].
void paintCog(
  Canvas canvas,
  Offset centre,
  double radius,
  Color colour,
  double turn,
) {
  final paint = Paint()
    ..color = colour
    ..style = PaintingStyle.stroke
    ..strokeWidth = radius * 0.24;
  canvas
    ..drawCircle(centre, radius * 0.66, paint)
    ..save()
    ..translate(centre.dx, centre.dy)
    ..rotate(turn);
  paint.strokeWidth = radius * 0.14;
  for (var spoke = 0; spoke < 2; spoke++) {
    canvas
      ..drawLine(Offset(-radius * 0.6, 0), Offset(radius * 0.6, 0), paint)
      ..rotate(pi / 2);
  }
  paint.style = PaintingStyle.fill;
  const teeth = 12;
  for (var tooth = 0; tooth < teeth; tooth++) {
    canvas
      ..rotate(2 * pi / teeth)
      ..drawRect(
        Rect.fromLTWH(-radius * 0.11, -radius, radius * 0.22, radius * 0.3),
        paint,
      );
  }
  canvas
    ..drawCircle(Offset.zero, radius * 0.2, paint)
    ..restore();
}

/// Shows a [drawing], which a screen reader passes by.
class DrawnPicture extends StatelessWidget {
  const DrawnPicture(
    this.drawing, {
    super.key,
    required this.width,
    this.colour = GrimColours.bone,
  });

  final Drawing drawing;
  final double width;
  final Color colour;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(width, width * drawing.size.height / drawing.size.width),
    painter: _DrawingPainter(drawing, colour),
  );
}

class _DrawingPainter extends CustomPainter {
  const _DrawingPainter(this.drawing, this.colour);

  final Drawing drawing;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) =>
      drawing.paintIn(canvas, Offset.zero & size, colour);

  @override
  bool shouldRepaint(_DrawingPainter old) =>
      old.drawing != drawing || old.colour != colour;
}

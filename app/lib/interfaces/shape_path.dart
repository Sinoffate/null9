import 'dart:ui';

/// The path that [data] describes in the letters of an SVG file.
///
/// Only what the app's own drawings use: M, L, H, V, C, Q, T, A and Z from the corner of the
/// drawing, and l, h, v, c, q and z from where the last one ended. Anything else is a mistake
/// in the drawing, and throws.
Path shapePath(String data) {
  final path = Path();
  final parts = _part.allMatches(data).map((match) => match[0]!).toList();
  var at = 0;
  double next() => double.parse(parts[at++]);
  var x = 0.0, y = 0.0;
  // Where the shape began, and Z goes back to.
  var startX = 0.0, startY = 0.0;
  // Where the last curve pulled to, which T mirrors.
  var pullX = 0.0, pullY = 0.0;
  var letter = '';
  while (at < parts.length) {
    if (_letter.hasMatch(parts[at])) {
      letter = parts[at++];
    } else if (letter == 'M') {
      letter = 'L';
    }
    if (letter != 'T' && letter != 'Q') (pullX, pullY) = (x, y);
    // Where the numbers of a small letter count from.
    final fromX = x, fromY = y;
    switch (letter) {
      case 'M':
        path.moveTo(x = startX = next(), y = startY = next());
      case 'l':
        path.lineTo(x += next(), y += next());
      case 'h':
        path.lineTo(x += next(), y);
      case 'v':
        path.lineTo(x, y += next());
      case 'c':
        path.cubicTo(
          fromX + next(),
          fromY + next(),
          fromX + next(),
          fromY + next(),
          x += next(),
          y += next(),
        );
      case 'q':
        path.quadraticBezierTo(
          fromX + next(),
          fromY + next(),
          x += next(),
          y += next(),
        );
      case 'L':
        path.lineTo(x = next(), y = next());
      case 'H':
        path.lineTo(x = next(), y);
      case 'V':
        path.lineTo(x, y = next());
      case 'C':
        path.cubicTo(next(), next(), next(), next(), x = next(), y = next());
      case 'Q':
        path.quadraticBezierTo(
          pullX = next(),
          pullY = next(),
          x = next(),
          y = next(),
        );
      case 'T':
        (pullX, pullY) = (2 * x - pullX, 2 * y - pullY);
        path.quadraticBezierTo(pullX, pullY, x = next(), y = next());
      case 'A':
        final radius = Radius.elliptical(next(), next());
        final turn = next();
        final isLarge = next() == 1, isClockwise = next() == 1;
        path.arcToPoint(
          Offset(x = next(), y = next()),
          radius: radius,
          rotation: turn,
          largeArc: isLarge,
          clockwise: isClockwise,
        );
      case 'Z' || 'z':
        path.close();
        (x, y) = (startX, startY);
      default:
        throw FormatException('Not a drawing', data);
    }
  }
  return path;
}

final _part = RegExp(r'[A-Za-z]|-?\d*\.?\d+');
final _letter = RegExp('[A-Za-z]');

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/person_looks.dart';

/// A picture inside the frame that its owner chose. Both together are [size] wide and high,
/// so [child] is [inside] of that.
class FramedPicture extends StatelessWidget {
  const FramedPicture({
    super.key,
    required this.frame,
    required this.size,
    required this.child,
  });

  /// How much of the size is left for the picture.
  static const inside = 0.8;

  /// A smaller picture has no frame, because nobody could tell which one it is.
  static const smallest = 32.0;

  final PictureFrame frame;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _FramePainter(frame, context.palette.frameColour(frame)),
    child: SizedBox.square(
      dimension: size,
      child: Center(child: child),
    ),
  );
}

class _FramePainter extends CustomPainter {
  const _FramePainter(this.frame, this.colour);

  final PictureFrame frame;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _side);
    for (final part in frame.paths) {
      final paint = Paint()..color = colour.withValues(alpha: part.opacity);
      if (part.stroke case final width?) {
        paint
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = width;
      }
      canvas.drawPath(part.path, paint);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.frame != frame || old.colour != colour;
}

/// Every frame is drawn in a box this wide and high.
const _side = 100.0;

/// A part of a frame. Without a [stroke], it is filled.
typedef FramePart = ({Path path, double? stroke, double opacity});

final Map<PictureFrame, List<FramePart>> _drawn = {};

extension FramePaths on PictureFrame {
  /// What the frame is made of, worked out once.
  List<FramePart> get paths => _drawn[this] ??= switch (this) {
    PictureFrame.ring => [_line(_track(4, 27), 5)],
    PictureFrame.double => [
      _line(_track(2, 29), 2.6),
      _line(_track(7, 25), 2.6),
    ],
    PictureFrame.dots => [
      _filled([
        for (final (at, _) in _around(4.5, 28))
          Path()..addOval(Rect.fromCircle(center: at, radius: 3.3)),
      ]),
    ],
    PictureFrame.waves => [_line(_waves(), 3)],
    PictureFrame.leaves => [
      _line(_track(7, 25), 1.8),
      _filled([
        for (final (at, angle) in _around(5, 24, start: 0.5))
          _turned(
            Path()..addOval(
              Rect.fromCenter(
                center: const Offset(0, -1),
                width: 5,
                height: 10.4,
              ),
            ),
            at,
            // They lean over in the direction of the edge.
            angle + 52 * pi / 180,
          ),
      ]),
    ],
    PictureFrame.petals => [
      for (final (first, opacity) in const [(0, 0.62), (1, 1.0)])
        _filled([
          for (final (i, (at, angle)) in _around(5, 20).indexed)
            if (i % 2 == first)
              _turned(
                Path()..addOval(
                  Rect.fromCenter(
                    center: Offset.zero,
                    width: 12.8,
                    height: 9.2,
                  ),
                ),
                at,
                angle,
              ),
        ], opacity: opacity),
    ],
    PictureFrame.stars => [
      _filled([
        for (final (i, (at, _)) in _around(4.5, 16, start: 0.5).indexed)
          _star(at, i.isEven ? 4.5 : 7.5),
      ]),
    ],
    PictureFrame.pixels => [_filled(_pixels().toList())],
  };
}

FramePart _line(Path path, double width) =>
    (path: path, stroke: width, opacity: 1);

FramePart _filled(List<Path> shapes, {double opacity = 1}) {
  final path = Path();
  for (final shape in shapes) {
    path.addPath(shape, Offset.zero);
  }
  return (path: path, stroke: null, opacity: opacity);
}

/// A square with round corners, [inset] from the edge. It starts at the left end of the
/// upper side.
Path _track(double inset, double corner) {
  final (near, far) = (inset, _side - inset);
  final radius = Radius.circular(corner);
  return Path()
    ..moveTo(near + corner, near)
    ..lineTo(far - corner, near)
    ..arcToPoint(Offset(far, near + corner), radius: radius)
    ..lineTo(far, far - corner)
    ..arcToPoint(Offset(far - corner, far), radius: radius)
    ..lineTo(near + corner, far)
    ..arcToPoint(Offset(near, far - corner), radius: radius)
    ..lineTo(near, near + corner)
    ..arcToPoint(Offset(near + corner, near), radius: radius)
    ..close();
}

/// [count] places along the edge with the same distance between them, and the direction of
/// the edge there. [start] is how far the first one is along, in distances.
List<(Offset, double)> _around(double inset, int count, {double start = 0}) {
  final edge = _track(inset, 27).computeMetrics().single;
  return [
    for (var i = 0; i < count; i++)
      if (edge.getTangentForOffset((i + start) * edge.length / count)
          case final here?)
        (here.position, here.vector.direction),
  ];
}

Path _turned(Path shape, Offset to, double angle) => shape.transform(
  (Matrix4.translationValues(to.dx, to.dy, 0)..rotateZ(angle)).storage,
);

/// It has four points.
Path _star(Offset at, double size) {
  final inner = size * 0.32;
  return Path()..addPolygon([
    for (final (x, y) in [
      (0.0, -size),
      (inner, -inner),
      (size, 0.0),
      (inner, inner),
      (0.0, size),
      (-inner, inner),
      (-size, 0.0),
      (-inner, -inner),
    ])
      at + Offset(x, y),
  ], true);
}

/// A line that swings around the edge, 24 times.
Path _waves() {
  const swings = 24, steps = 10;
  final places = _around(5, swings * steps);
  return Path()..addPolygon([
    for (final (i, (at, angle)) in places.indexed)
      at + Offset.fromDirection(angle - pi / 2, 2.8 * sin(2 * pi * i / steps)),
  ], true);
}

Iterable<Path> _pixels() sync* {
  const rows = [
    '....###.#.#.#.##....',
    '...##############...',
    '..##............##..',
    '.##..............##.',
    '##................##',
    '##................##',
    '##................#.',
    '.#................##',
    '##................#.',
    '.#................##',
    '##................#.',
    '.#................##',
    '##................#.',
    '.#................##',
    '##................##',
    '##................##',
    '.##..............##.',
    '..##............##..',
    '...##############...',
    '....##.#.#.#.###....',
  ];
  for (final (y, row) in rows.indexed) {
    for (var x = 0; x < row.length; x++) {
      if (row[x] != '#') continue;
      // A little larger, so that no lines show between them.
      yield Path()..addRect(Rect.fromLTWH(x * 5, y * 5, 5.2, 5.2));
    }
  }
}

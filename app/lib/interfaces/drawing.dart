import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'shape_path.dart';

/// One shape of a [Drawing]: a path with a filling or a line.
@immutable
class Shape {
  Shape.fill(String data, this.colour, {this.opacity = 1, this.fade})
    : path = shapePath(data),
      width = null;

  /// Only the line along [data], [width] wide.
  Shape.line(String data, this.colour, double this.width, {this.opacity = 1})
    : path = shapePath(data),
      fade = null;

  Shape.circle(
    double x,
    double y,
    double radius,
    this.colour, {
    this.opacity = 1,
  }) : path = Path()
         ..addOval(Rect.fromCircle(center: Offset(x, y), radius: radius)),
       width = null,
       fade = null;

  final Path path;
  final Color colour;
  final double opacity;

  /// Null for a filled shape.
  final double? width;

  /// From [colour] at the top of the shape to this at its bottom. Null for one colour.
  final Color? fade;

  void paint(Canvas canvas) {
    final paint = Paint()..color = colour.withValues(alpha: colour.a * opacity);
    if (width case final width?) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    if (fade case final fade?) {
      final area = path.getBounds();
      paint.shader = ui.Gradient.linear(area.topCenter, area.bottomCenter, [
        colour,
        fade,
      ]);
    }
    canvas.drawPath(path, paint);
  }
}

/// A small picture of shapes, [size] large before anything scales it.
///
/// It has no words of its own, so whatever shows it says what it means.
class Drawing extends StatelessWidget {
  const Drawing(this.shapes, {super.key, required this.size, this.scale = 1});

  final List<Shape> shapes;
  final Size size;
  final double scale;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: size * scale, painter: _ShapePainter(shapes, scale));
}

class _ShapePainter extends CustomPainter {
  const _ShapePainter(this.shapes, this.scale);

  final List<Shape> shapes;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(scale);
    for (final shape in shapes) {
      shape.paint(canvas);
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      shapes != old.shapes || scale != old.scale;

  @override
  bool? hitTest(Offset position) => null;
}

import 'package:flutter/widgets.dart';

import '../shape_path.dart';

/// One shape of a drawing with dark outlines: a filling, a line around it, or both.
class Part {
  Part(String data, {this.fill, this.line, this.width = 0})
    : path = shapePath(data);

  /// The same on the other side of a person.
  Part.mirrored(String data, {this.fill, this.line, this.width = 0})
    : path = shapePath(data).transform(_mirror.storage);

  Part.oval(
    double x,
    double y,
    double across,
    double down, {
    this.fill,
    this.line,
    this.width = 0,
  }) : path = Path()
         ..addOval(
           Rect.fromCenter(
             center: Offset(x, y),
             width: across * 2,
             height: down * 2,
           ),
         );

  final Path path;
  final Color? fill;
  final Color? line;
  final double width;

  static final _mirror = Matrix4.diagonal3Values(-1, 1, 1)
    ..setTranslationRaw(240, 0, 0);

  /// With every colour as [tone] makes it.
  void paint(Canvas canvas, [Color Function(Color colour)? tone]) {
    Color toned(Color colour) => tone?.call(colour) ?? colour;
    if (fill case final fill?) {
      canvas.drawPath(path, Paint()..color = toned(fill));
    }
    if (line case final line?) {
      canvas.drawPath(
        path,
        Paint()
          ..color = toned(line)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }
}

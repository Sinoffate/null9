import 'package:material_ui/material_ui.dart';

/// Edges like those of old programs: light above and on the left, dark below and on the
/// right, so that a button seems to stand out. With [isSunken] it is the other way round.
///
/// A border with a [side] of its own is drawn plain.
class RaisedBorder extends RoundedRectangleBorder {
  const RaisedBorder({super.side, super.borderRadius, this.isSunken = false});

  final bool isSunken;

  static const _light = Color(0x59FFFFFF), _dark = Color(0x8C000000);

  @override
  RaisedBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
  }) => RaisedBorder(
    side: side ?? this.side,
    borderRadius: borderRadius ?? this.borderRadius,
    isSunken: isSunken,
  );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style != BorderStyle.none) {
      super.paint(canvas, rect, textDirection: textDirection);
      return;
    }
    final edge = rect.deflate(0.5);
    void line(Color colour, Offset corner) => canvas.drawPath(
      Path()
        ..moveTo(edge.left, edge.bottom)
        ..lineTo(corner.dx, corner.dy)
        ..lineTo(edge.right, edge.top),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = colour,
    );
    line(isSunken ? _dark : _light, edge.topLeft);
    line(isSunken ? _light : _dark, edge.bottomRight);
  }

  @override
  bool operator ==(Object other) =>
      other is RaisedBorder && other.isSunken == isSunken && super == other;

  @override
  int get hashCode => Object.hash(super.hashCode, isSunken);
}
